//! Transcription audio -> notes MIDI avec Basic Pitch (modèle ONNX embarqué).
//!
//! Le modèle `nmp.onnx` (Basic Pitch ICASSP 2022, Apache 2.0) est embarqué dans
//! le binaire avec `include_bytes!`. Il prend en entrée une fenêtre d'audio brut
//! et calcule lui-même la représentation temps-fréquence : le HCQT (3
//! harmoniques, 264 bins de contours, soit 3 bins par demi-ton) et le
//! `HarmonicStacking` sont des couches du graphe ONNX. Côté Rust il ne reste
//! donc que le fenêtrage, l'inférence et le décodage des activations.
//!
//! Le décodage reproduit `basic_pitch.note_creation.output_to_notes_polyphonic` :
//! onsets inférés depuis les frames, maxima locaux stricts, seuils onset 0,5 /
//! frame 0,3, longueur minimale 127,7 ms (défaut de basic_pitch 0.4), puis le « melodia trick ». Les instants
//! suivent `model_frames_to_time` (décalage de fenêtre + offset d'alignement).
//!
//! Références : `src/auto_sheet/transcribe.py` (moteur Python, via la librairie
//! `basic-pitch`) et `spotify/basic-pitch-ts` pour l'implémentation TypeScript.
//!
//! La version d'`ort` est épinglée (`=2.0.0-rc.10`, donc ONNX Runtime 1.22 côté
//! binaires précompilés) parce que les binaires macOS arm64 plus récents
//! dérivent numériquement : les activations restent proches mais le Mi2 de
//! `guitar_chord.wav` passe sous le seuil de frame et sa segmentation ne
//! correspond plus au moteur Python. Avec cette version, les postérieurs
//! collent à ONNX Runtime officiel à ~1e-7 et les fixtures d'or sont
//! reproduites au tick MIDI près.

use std::sync::{Mutex, OnceLock};

use anyhow::{anyhow, bail, Context, Result};
use ndarray::Array2;
use ort::session::Session;
use ort::value::Tensor;

use auto_sheet_model::MidiNote;

/// Modèle Basic Pitch ICASSP 2022 (Spotify, Apache 2.0), embarqué.
const NMP_ONNX: &[u8] = include_bytes!("../assets/nmp.onnx");

/// Nom de l'entrée du modèle.
const INPUT_NAME: &str = "serving_default_input_2:0";
/// Sortie « frame » (activation des notes tenues).
const OUTPUT_NOTE: &str = "StatefulPartitionedCall:1";
/// Sortie « onset » (activation des attaques).
const OUTPUT_ONSET: &str = "StatefulPartitionedCall:2";

/// Taux d'échantillonnage attendu par le modèle.
pub const SAMPLE_RATE: u32 = 22050;
/// Hop d'analyse : une frame de sortie toutes les 256 samples (86,13 fps).
pub const FFT_HOP: usize = 256;
/// Nombre de samples d'une fenêtre d'entrée : 2 s moins un hop (43844).
pub const AUDIO_N_SAMPLES: usize = 43844;
/// Frames de sortie par fenêtre de 2 s (86 * 2).
pub const ANNOT_N_FRAMES: usize = 172;
/// Frames de recouvrement entre fenêtres consécutives.
pub const OVERLAPPING_FRAMES: usize = 30;
/// Seuil d'activation des onsets.
pub const ONSET_THRESHOLD: f32 = 0.5;
/// Seuil d'activation des frames (note tenue).
pub const FRAME_THRESHOLD: f32 = 0.3;
/// Longueur minimale d'une note, en millisecondes.
pub const MIN_NOTE_LENGTH_MS: f64 = 127.7;
/// Nombre de frames consécutives sous le seuil avant de couper une note.
pub const ENERGY_TOLERANCE: usize = 11;

/// Décalage entre l'index de bin de contour et la hauteur MIDI (La0 = 21).
const MIDI_OFFSET: i32 = 21;
/// Dernier bin de hauteur exploitable (87 = Do8).
const MAX_FREQ_IDX: usize = 87;
/// Correction d'alignement temporel de Basic Pitch, en secondes.
const MAGIC_ALIGNMENT_OFFSET: f64 = 0.0018;
/// Nombre de frames par seconde dans les sorties du modèle.
const ANNOTATIONS_FPS: f64 = SAMPLE_RATE as f64 / FFT_HOP as f64;

/// Sorties du modèle pour tout l'audio : notes et onsets, par frame.
///
/// La troisième sortie (contours, utilisée par Basic Pitch pour les pitch
/// bends) n'est pas exploitée : le contrat `MidiNote` n'a pas de hauteur
/// continue.
struct ModelOutput {
    note: Array2<f32>,
    onset: Array2<f32>,
}

/// Transcrit un signal mono en notes MIDI.
///
/// `sample_rate` peut être différent de 22050 : le signal est rééchantillonné
/// en interne.
pub fn transcribe(samples: &[f32], sample_rate: u32) -> Result<Vec<MidiNote>> {
    if samples.is_empty() {
        return Ok(Vec::new());
    }
    if sample_rate == 0 {
        bail!("fréquence d'échantillonnage nulle");
    }
    let audio = resample(samples, sample_rate, SAMPLE_RATE);
    let output = run_model(&audio)?;
    let n_frames = output.note.nrows();
    if n_frames < 2 {
        return Ok(Vec::new());
    }
    let min_note_len = (MIN_NOTE_LENGTH_MS / 1000.0 * ANNOTATIONS_FPS).round() as usize;
    let onsets = infer_onsets(&output.onset, &output.note, 2);
    let events = output_to_notes_polyphonic(
        &onsets,
        &output.note,
        ONSET_THRESHOLD,
        FRAME_THRESHOLD,
        min_note_len,
        ENERGY_TOLERANCE,
    );
    let times = frames_to_time(n_frames);
    let mut notes: Vec<MidiNote> = events
        .into_iter()
        .map(|(start, end, pitch)| MidiNote {
            start: times[start],
            end: times[end.min(n_frames - 1)],
            pitch,
        })
        .collect();
    notes.sort_by(|a, b| {
        a.start
            .partial_cmp(&b.start)
            .unwrap_or(std::cmp::Ordering::Equal)
            .then(a.pitch.cmp(&b.pitch))
    });
    Ok(notes)
}

/// Session ONNX partagée : le modèle est chargé une seule fois par processus.
fn session() -> Result<&'static Mutex<Session>> {
    if let Some(existing) = SESSION.get() {
        return Ok(existing);
    }
    let session = Session::builder()
        .context("construction de la session ONNX")?
        .commit_from_memory(NMP_ONNX)
        .context("chargement du modèle Basic Pitch embarqué")?;
    let _ = SESSION.set(Mutex::new(session));
    SESSION.get().context("session ONNX indisponible")
}

static SESSION: OnceLock<Mutex<Session>> = OnceLock::new();

/// Découpe l'audio en fenêtres, lance le modèle et recolle les sorties.
fn run_model(audio: &[f32]) -> Result<ModelOutput> {
    let overlap_len = OVERLAPPING_FRAMES * FFT_HOP;
    let hop_size = AUDIO_N_SAMPLES - overlap_len;
    let n_olap = OVERLAPPING_FRAMES / 2;
    let n_frames_per_window = ANNOT_N_FRAMES - OVERLAPPING_FRAMES;

    // Basic Pitch centre l'audio en ajoutant la moitié du recouvrement en tête.
    let mut padded = vec![0.0f32; overlap_len / 2];
    padded.extend_from_slice(audio);

    let mut note: Vec<f32> = Vec::new();
    let mut onset: Vec<f32> = Vec::new();
    let mut n_freqs = 0;

    let session = session()?;
    let mut session = session
        .lock()
        .map_err(|error| anyhow!("session ONNX empoisonnée : {error}"))?;

    let mut start = 0;
    while start < padded.len() {
        let mut window = vec![0.0f32; AUDIO_N_SAMPLES];
        let end = (start + AUDIO_N_SAMPLES).min(padded.len());
        window[..end - start].copy_from_slice(&padded[start..end]);
        start += hop_size;

        let input = Tensor::from_array((vec![1i64, AUDIO_N_SAMPLES as i64, 1i64], window))
            .map_err(|error| anyhow!("tenseur d'entrée : {error}"))?;
        let outputs = session
            .run(ort::inputs![INPUT_NAME => input])
            .context("inférence Basic Pitch")?;

        let note_window = extract_frames(&outputs, OUTPUT_NOTE)?;
        let onset_window = extract_frames(&outputs, OUTPUT_ONSET)?;
        n_freqs = note_window.ncols();

        // On retire la moitié du recouvrement en début et en fin de fenêtre.
        note.extend(
            note_window
                .slice(ndarray::s![n_olap..ANNOT_N_FRAMES - n_olap, ..])
                .iter()
                .copied(),
        );
        onset.extend(
            onset_window
                .slice(ndarray::s![n_olap..ANNOT_N_FRAMES - n_olap, ..])
                .iter()
                .copied(),
        );
    }

    // Tronque au nombre de frames attendu pour la durée réelle de l'audio.
    let expected = ((audio.len() as f64 / hop_size as f64) * n_frames_per_window as f64) as usize;
    let n_frames = expected.min(note.len() / n_freqs.max(1));
    if n_frames == 0 {
        return Ok(ModelOutput {
            note: Array2::zeros((0, n_freqs)),
            onset: Array2::zeros((0, n_freqs)),
        });
    }
    let note = Array2::from_shape_vec((n_frames, n_freqs), note[..n_frames * n_freqs].to_vec())
        .map_err(|error| anyhow!("sorties note : {error}"))?;
    let onset = Array2::from_shape_vec((n_frames, n_freqs), onset[..n_frames * n_freqs].to_vec())
        .map_err(|error| anyhow!("sorties onset : {error}"))?;
    Ok(ModelOutput { note, onset })
}

/// Extrait une sortie 3D `(1, n_frames, n_freqs)` en matrice de frames.
fn extract_frames(outputs: &ort::session::SessionOutputs<'_>, name: &str) -> Result<Array2<f32>> {
    let value = outputs
        .get(name)
        .ok_or_else(|| anyhow!("sortie ONNX absente : {name}"))?;
    let (shape, data) = value
        .try_extract_tensor::<f32>()
        .with_context(|| format!("sortie ONNX {name} en f32 attendue"))?;
    let dims: Vec<usize> = shape.iter().map(|dim| *dim as usize).collect();
    if dims.len() != 3 {
        bail!("sortie ONNX {name} : 3 dimensions attendues, obtenu {dims:?}");
    }
    Array2::from_shape_vec((dims[1], dims[2]), data.to_vec())
        .map_err(|error| anyhow!("sortie ONNX {name} : {error}"))
}

/// Onsets complétés par les montées brutales d'énergie des frames.
///
/// Port de `get_infered_onsets` : on garde le maximum entre les onsets prédits
/// et la dérivée positive des frames, remise à l'échelle du max des onsets.
fn infer_onsets(onsets: &Array2<f32>, frames: &Array2<f32>, n_diff: usize) -> Array2<f32> {
    let (n_frames, n_freqs) = frames.dim();
    let mut frame_diff = Array2::<f32>::zeros((n_frames, n_freqs));
    for i in 0..n_frames {
        for f in 0..n_freqs {
            let mut min_diff = f32::INFINITY;
            for n in 1..=n_diff {
                let previous = if i >= n { frames[[i - n, f]] } else { 0.0 };
                min_diff = min_diff.min(frames[[i, f]] - previous);
            }
            frame_diff[[i, f]] = min_diff;
        }
    }
    for value in frame_diff.iter_mut() {
        if *value < 0.0 {
            *value = 0.0;
        }
    }
    for i in 0..n_diff.min(n_frames) {
        for f in 0..n_freqs {
            frame_diff[[i, f]] = 0.0;
        }
    }
    let max_onset = onsets.iter().copied().fold(0.0f32, f32::max);
    let max_diff = frame_diff.iter().copied().fold(0.0f32, f32::max);
    if max_diff > 0.0 {
        for value in frame_diff.iter_mut() {
            *value = max_onset * *value / max_diff;
        }
    }
    let mut result = onsets.clone();
    for ((i, f), value) in result.indexed_iter_mut() {
        *value = value.max(frame_diff[[i, f]]);
    }
    result
}

/// Décode les activations en notes `(première frame, frame de fin, hauteur)`.
///
/// Port de `output_to_notes_polyphonic` (sans les variantes de fréquence
/// min/max, non utilisées par le moteur Python).
fn output_to_notes_polyphonic(
    onsets: &Array2<f32>,
    frames: &Array2<f32>,
    onset_thresh: f32,
    frame_thresh: f32,
    min_note_len: usize,
    energy_tol: usize,
) -> Vec<(usize, usize, i32)> {
    let (n_frames, n_freqs) = frames.dim();
    if n_frames < 3 || n_freqs == 0 {
        return Vec::new();
    }

    // scipy.signal.argrelmax(onsets, axis=0) : maxima stricts, jamais aux bords.
    let mut peaks: Vec<(usize, usize)> = Vec::new();
    for i in 1..n_frames - 1 {
        for f in 0..n_freqs {
            let value = onsets[[i, f]];
            if value > onsets[[i - 1, f]] && value > onsets[[i + 1, f]] && value >= onset_thresh {
                peaks.push((i, f));
            }
        }
    }
    // numpy parcourt temps croissant puis fréquence croissante ; Basic Pitch
    // inverse pour traiter les onsets du plus récent au plus ancien.
    peaks.reverse();

    let mut remaining = frames.to_owned();
    let mut events: Vec<(usize, usize, i32)> = Vec::new();

    for (note_start, freq_idx) in peaks {
        if note_start >= n_frames - 1 {
            continue;
        }
        // Fin de note : quand l'énergie reste sous le seuil energy_tol frames.
        let mut i = note_start + 1;
        let mut k = 0usize;
        while i < n_frames - 1 && k < energy_tol {
            if remaining[[i, freq_idx]] < frame_thresh {
                k += 1;
            } else {
                k = 0;
            }
            i += 1;
        }
        i -= k;
        if i - note_start <= min_note_len {
            continue;
        }
        clear_band(&mut remaining, note_start..i, freq_idx);
        events.push((note_start, i, freq_idx as i32 + MIDI_OFFSET));
    }

    // « melodia trick » : les zones d'énergie restantes deviennent des notes.
    loop {
        let mut best: Option<(usize, usize, f32)> = None;
        for i in 0..n_frames {
            for f in 0..n_freqs {
                let value = remaining[[i, f]];
                if best.is_none_or(|(_, _, current)| value > current) {
                    best = Some((i, f, value));
                }
            }
        }
        let Some((middle, freq_idx, max_value)) = best else {
            break;
        };
        if max_value <= frame_thresh {
            break;
        }
        remaining[[middle, freq_idx]] = 0.0;

        // Vers l'avant.
        let mut i = middle + 1;
        let mut k = 0usize;
        while i < n_frames - 1 && k < energy_tol {
            if remaining[[i, freq_idx]] < frame_thresh {
                k += 1;
            } else {
                k = 0;
            }
            clear_band_at(&mut remaining, i, freq_idx);
            i += 1;
        }
        let end = i - 1 - k;

        // Vers l'arrière.
        let mut i = middle as isize - 1;
        let mut k = 0usize;
        while i > 0 && k < energy_tol {
            let frame = i as usize;
            if remaining[[frame, freq_idx]] < frame_thresh {
                k += 1;
            } else {
                k = 0;
            }
            clear_band_at(&mut remaining, frame, freq_idx);
            i -= 1;
        }
        let start = (i + 1) as usize + k;

        if (end as isize - start as isize) <= min_note_len as isize {
            continue;
        }
        events.push((start, end, freq_idx as i32 + MIDI_OFFSET));
    }

    events
}

/// Met à zéro une bande d'énergie sur une plage de frames (freq et voisines).
fn clear_band(remaining: &mut Array2<f32>, frames: std::ops::Range<usize>, freq_idx: usize) {
    for frame in frames {
        clear_band_at(remaining, frame, freq_idx);
    }
}

/// Met à zéro une case d'énergie et ses voisines en fréquence.
fn clear_band_at(remaining: &mut Array2<f32>, frame: usize, freq_idx: usize) {
    remaining[[frame, freq_idx]] = 0.0;
    if freq_idx < MAX_FREQ_IDX {
        remaining[[frame, freq_idx + 1]] = 0.0;
    }
    if freq_idx > 0 {
        remaining[[frame, freq_idx - 1]] = 0.0;
    }
}

/// Instants des frames de sortie, en secondes (`model_frames_to_time`).
fn frames_to_time(n_frames: usize) -> Vec<f64> {
    let hop = FFT_HOP as f64;
    let sample_rate = SAMPLE_RATE as f64;
    let window_offset = (hop / sample_rate)
        * (ANNOT_N_FRAMES as f64 - AUDIO_N_SAMPLES as f64 / hop)
        + MAGIC_ALIGNMENT_OFFSET;
    (0..n_frames)
        .map(|index| {
            let original = index as f64 * hop / sample_rate;
            let window_number = (index / ANNOT_N_FRAMES) as f64;
            original - window_offset * window_number
        })
        .collect()
}

/// Rééchantillonne un signal mono, par interpolation sinc fenêtrée.
///
/// Approximation du rééchantillonnage `soxr_hq` utilisé par librosa dans le
/// moteur Python : filtre passe-bas (sinc tronquée + fenêtre de Kaiser) dont la
/// fréquence de coupure suit le rapport de taux, donc pas de repliement au
/// sous-échantillonnage.
fn resample(samples: &[f32], from: u32, to: u32) -> Vec<f32> {
    if from == to || samples.is_empty() {
        return samples.to_vec();
    }
    let ratio = to as f64 / from as f64;
    let cutoff = ratio.min(1.0);
    let half = 16usize;
    let beta = 8.6_f64;
    let out_len = ((samples.len() as f64) * ratio).round() as usize;
    let mut out = Vec::with_capacity(out_len);
    for index in 0..out_len {
        let position = index as f64 / ratio;
        let center = position.floor() as isize;
        let mut sum = 0.0f64;
        let mut weight_sum = 0.0f64;
        for tap in -(half as isize)..=half as isize {
            let sample_index = center + tap;
            if sample_index < 0 || sample_index >= samples.len() as isize {
                continue;
            }
            let distance = position - sample_index as f64;
            let window = kaiser(distance / (half as f64 + 1.0), beta);
            let weight = sinc(distance * cutoff) * cutoff * window;
            sum += samples[sample_index as usize] as f64 * weight;
            weight_sum += weight;
        }
        out.push(if weight_sum != 0.0 {
            (sum / weight_sum) as f32
        } else {
            0.0
        });
    }
    out
}

fn sinc(x: f64) -> f64 {
    if x.abs() < 1e-12 {
        1.0
    } else {
        let pix = std::f64::consts::PI * x;
        pix.sin() / pix
    }
}

/// Fenêtre de Kaiser, via la fonction de Bessel I0 en série.
fn kaiser(x: f64, beta: f64) -> f64 {
    if x.abs() >= 1.0 {
        return 0.0;
    }
    let argument = 1.0 - x * x;
    bessel_i0(beta * argument.sqrt()) / bessel_i0(beta)
}

fn bessel_i0(x: f64) -> f64 {
    let mut sum = 1.0f64;
    let mut term = 1.0f64;
    for k in 1..32 {
        term *= (x / (2.0 * k as f64)).powi(2);
        sum += term;
        if term < 1e-12 * sum {
            break;
        }
    }
    sum
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn frames_to_time_aligns_on_windows() {
        let times = frames_to_time(4 * ANNOT_N_FRAMES);
        assert!((times[0] - 0.0).abs() < 1e-12);
        let step = FFT_HOP as f64 / SAMPLE_RATE as f64;
        assert!((times[1] - step).abs() < 1e-9);
        assert!((times[ANNOT_N_FRAMES - 1] - (ANNOT_N_FRAMES - 1) as f64 * step).abs() < 1e-9);
        // Le passage à la fenêtre suivante retranche le décalage de recouvrement.
        let reduced = times[ANNOT_N_FRAMES] - times[ANNOT_N_FRAMES - 1];
        assert!(
            (step - reduced - 0.010326).abs() < 1e-6,
            "décalage : {:.6}",
            step - reduced
        );
    }

    #[test]
    fn resample_keeps_pitch_and_level() {
        let from = 44100u32;
        let samples: Vec<f32> = (0..from)
            .map(|index| (2.0 * std::f32::consts::PI * 440.0 * index as f32 / from as f32).sin())
            .collect();
        let out = resample(&samples, from, SAMPLE_RATE);
        assert!((out.len() as f64 - SAMPLE_RATE as f64).abs() <= 1.0);
        // Traversées par zéro montantes : 440 par seconde.
        let crossings = out
            .windows(2)
            .filter(|pair| pair[0] <= 0.0 && pair[1] > 0.0)
            .count();
        assert!(
            (crossings as i64 - 440).abs() <= 2,
            "traversées : {crossings}"
        );
        let peak = out.iter().fold(0.0f32, |acc, value| acc.max(value.abs()));
        assert!((peak - 1.0).abs() < 0.05, "amplitude : {peak}");
    }

    #[test]
    fn detects_a_single_onset_band() {
        let n_frames = 40;
        let n_freqs = 88;
        let mut onsets = Array2::<f32>::zeros((n_frames, n_freqs));
        let mut frames = Array2::<f32>::zeros((n_frames, n_freqs));
        for frame in 5..25 {
            frames[[frame, 40]] = 0.9;
        }
        onsets[[5, 40]] = 0.9;
        let events =
            output_to_notes_polyphonic(&onsets, &frames, ONSET_THRESHOLD, FRAME_THRESHOLD, 5, 11);
        let detected: Vec<(usize, i32)> = events
            .iter()
            .map(|(start, _, pitch)| (*start, *pitch))
            .collect();
        assert_eq!(detected.first(), Some(&(5, 61)));
    }
}

//! Décodage audio, suivi de tempo et estimation de la mesure.
//!
//! - decode_mono : décode un fichier (wav/mp3/...) en mono f32 au taux demandé
//!   (rééchantillonnage simple accepté, qualité suffisante pour l'analyse).
//! - analyse_rhythm : analyse complète en un passage (beats, tempo, mesure).
//! - beat_times / meter : accès fins à cette analyse, sans recalcul.
//!
//! Le suivi de tempo reproduit librosa.beat.beat_track (flux spectral en log sur
//! une STFT 2048/512, tempo par autocorrélation, suivi dynamique gaussien puis
//! backtracking). Seuils identiques au moteur Python : moins de 2 s d'audio,
//! audio silencieux ou moins de 4 beats détectés donnent `None`.
//!
//! Correction d'octave rythmique : après l'autocorrélation, les niveaux ÷3, ÷2,
//! ×1, ×2 et ×3 de la période candidate sont suivis séparément et l'on retient
//! celui dont les beats captent le plus d'énergie d'onsets, pondéré par une loi
//! a priori resserrée autour de 110 BPM. Sans cela, une musique à subdivision
//! régulière (clics à 240 sous un tempo de 120) verrouille sur la subdivision.
//!
//! Écarts assumés avec librosa : ni l'enveloppe d'onsets ni les noyaux du suivi
//! dynamique ne sont reproduits au coefficient près. Sur les clics de test
//! (0,499 s réels entre deux clics), le tempo estime 120,1 BPM ; les beats
//! tombent sur des trames entières, donc les intervalles alternent entre 0,488
//! et 0,511 s, soit ±2,2 % autour de la valeur théorique.

use std::path::Path;

use anyhow::{bail, Context, Result};
use rustfft::num_complex::Complex32;
use rustfft::{Fft, FftPlanner};
use symphonia::core::audio::SampleBuffer;
use symphonia::core::codecs::DecoderOptions;
use symphonia::core::errors::Error as SymphoniaError;
use symphonia::core::formats::FormatOptions;
use symphonia::core::io::MediaSourceStream;
use symphonia::core::meta::MetadataOptions;
use symphonia::core::probe::Hint;

/// Taille de la fenêtre STFT, en échantillons.
const FFT_SIZE: usize = 2048;

/// Pas entre deux trames STFT, en échantillons.
const HOP: usize = 512;

/// Compression logarithmique appliquée aux magnitudes avant le flux spectral.
const LOG_GAMMA: f32 = 10.0;

/// Durée minimale (secondes) pour tenter un suivi de tempo.
const MIN_DURATION: f64 = 2.0;

/// Nombre minimal de beats pour considérer le suivi exploitable.
const MIN_BEATS: usize = 4;

/// Amplitude crête en dessous de laquelle l'audio est considéré silencieux.
const SILENCE_PEAK: f32 = 1e-4;

/// Bornes de tempo prises en compte par l'autocorrélation.
const MIN_BPM: f64 = 60.0;
const MAX_BPM: f64 = 300.0;

/// Tempo de référence de la loi a priori (résolution de l'ambiguïté d'octave).
const PRIOR_BPM: f64 = 120.0;

/// Écart-type (en octaves) de la loi a priori sur le tempo.
const PRIOR_STD_OCTAVES: f64 = 1.0;

/// Rigidité de la pénalité de transition du suivi dynamique.
const TIGHTNESS: f64 = 100.0;

/// Niveaux d'octave testés autour de la période issue de l'autocorrélation.
const OCTAVE_LEVELS: [f64; 5] = [1.0 / 3.0, 0.5, 1.0, 2.0, 3.0];

/// Tempo privilégié lors du choix d'octave (BPM).
const OCTAVE_PRIOR_BPM: f64 = 110.0;

/// Largeur (en octaves) de la loi a priori du choix d'octave.
const OCTAVE_PRIOR_STD_OCTAVES: f64 = 0.6;

/// Décode un fichier audio en mono f32 au taux demandé.
pub fn decode_mono(path: &Path, sample_rate: u32) -> Result<Vec<f32>> {
    if sample_rate == 0 {
        bail!("taux d'échantillonnage cible nul");
    }
    let file =
        std::fs::File::open(path).with_context(|| format!("ouverture de {}", path.display()))?;
    let stream = MediaSourceStream::new(Box::new(file), Default::default());

    let mut hint = Hint::new();
    if let Some(extension) = path.extension().and_then(|value| value.to_str()) {
        hint.with_extension(extension);
    }

    let probed = symphonia::default::get_probe()
        .format(
            &hint,
            stream,
            &FormatOptions::default(),
            &MetadataOptions::default(),
        )
        .with_context(|| format!("format audio non reconnu : {}", path.display()))?;
    let mut format = probed.format;
    let track = format.default_track().context("aucune piste audio")?;
    let track_id = track.id;
    let mut decoder = symphonia::default::get_codecs()
        .make(&track.codec_params, &DecoderOptions::default())
        .context("codec audio non pris en charge")?;

    let mut mono: Vec<f32> = Vec::new();
    let mut buffer: Option<SampleBuffer<f32>> = None;
    let mut source_rate = track.codec_params.sample_rate.unwrap_or(sample_rate);

    loop {
        let packet = match format.next_packet() {
            Ok(packet) => packet,
            Err(SymphoniaError::IoError(error))
                if error.kind() == std::io::ErrorKind::UnexpectedEof =>
            {
                break
            }
            Err(SymphoniaError::ResetRequired) => break,
            Err(error) => {
                return Err(error).with_context(|| format!("lecture de {}", path.display()))
            }
        };
        if packet.track_id() != track_id {
            continue;
        }
        let decoded = match decoder.decode(&packet) {
            Ok(decoded) => decoded,
            // Paquet corrompu : on saute, le reste du flux reste exploitable.
            Err(SymphoniaError::DecodeError(_)) => continue,
            Err(error) => {
                return Err(error).with_context(|| format!("décodage de {}", path.display()))
            }
        };
        let spec = *decoded.spec();
        source_rate = spec.rate;
        let channels = spec.channels.count().max(1);
        let frames = decoded.frames();
        if frames == 0 {
            continue;
        }
        let slot = match &mut buffer {
            Some(existing) if existing.capacity() >= frames * channels => existing,
            _ => {
                buffer = Some(SampleBuffer::<f32>::new(frames as u64, spec));
                buffer.as_mut().expect("tampon fraîchement alloué")
            }
        };
        slot.copy_interleaved_ref(decoded);
        let samples = slot.samples();
        mono.reserve(frames);
        for frame in 0..frames {
            let base = frame * channels;
            let mut sum = 0.0_f32;
            for channel in 0..channels {
                sum += samples[base + channel];
            }
            mono.push(sum / channels as f32);
        }
    }

    if mono.is_empty() || source_rate == sample_rate {
        return Ok(mono);
    }
    Ok(resample_linear(&mono, source_rate, sample_rate))
}

/// Rééchantillonnage linéaire, suffisant pour l'analyse rythmique.
fn resample_linear(samples: &[f32], source: u32, target: u32) -> Vec<f32> {
    let step = source as f64 / target as f64;
    let length = ((samples.len() as f64) * target as f64 / source as f64).round() as usize;
    let length = length.max(1);
    let mut out = Vec::with_capacity(length);
    let last = samples.len() - 1;
    for index in 0..length {
        let position = index as f64 * step;
        let left = position.floor();
        let fraction = (position - left) as f32;
        let left = (left as usize).min(last);
        let right = (left + 1).min(last);
        out.push(samples[left] + (samples[right] - samples[left]) * fraction);
    }
    out
}

/// Analyse rythmique d'un signal mono, calculée en un seul passage.
#[derive(Debug, Clone, PartialEq)]
pub struct RhythmAnalysis {
    /// Instants des beats détectés, en secondes.
    pub beats: Vec<f64>,
    /// Tempo estimé, en BPM, déduit de l'intervalle moyen de la grille de beats.
    pub bpm: f64,
    /// Nombre de temps par mesure estimé (2, 3 ou 4).
    pub meter: u8,
}

/// Enveloppe d'onsets, tempo, beats et mesure en un seul calcul.
///
/// Retourne None si l'audio dure moins de 2 s, s'il est silencieux ou si moins
/// de 4 beats sont détectés (mêmes conditions que le moteur Python).
pub fn analyse_rhythm(samples: &[f32], sample_rate: u32) -> Option<RhythmAnalysis> {
    let analysis = analyse(samples, sample_rate)?;
    let frames_per_second = sample_rate as f64 / HOP as f64;
    let beats: Vec<f64> = analysis
        .beats
        .iter()
        .map(|frame| *frame as f64 / frames_per_second)
        .collect();
    // Le tempo décrit la grille effectivement retournée, pas seulement la
    // période de l'autocorrélation (les beats tombent sur des trames entières).
    let bpm = grid_bpm(&beats).unwrap_or(60.0 * frames_per_second / analysis.period);
    Some(RhythmAnalysis {
        beats,
        bpm,
        meter: estimate_meter(&analysis.onset, &analysis.beats),
    })
}

/// Instants des beats détectés (secondes), voir `analyse_rhythm`.
pub fn beat_times(samples: &[f32], sample_rate: u32) -> Option<Vec<f64>> {
    analyse_rhythm(samples, sample_rate).map(|analysis| analysis.beats)
}

/// Nombre de temps par mesure estimé (2, 3 ou 4), 4 par défaut.
pub fn meter(samples: &[f32], sample_rate: u32) -> u8 {
    analyse_rhythm(samples, sample_rate).map_or(4, |analysis| analysis.meter)
}

/// Mesure estimée depuis l'enveloppe d'onsets et les trames de beats.
fn estimate_meter(onset: &[f32], beats: &[usize]) -> u8 {
    if beats.len() < 8 {
        return 4;
    }

    // Énergie beat-synchrone : moyenne de l'enveloppe d'onsets entre deux beats.
    let mut energies = Vec::with_capacity(beats.len() - 1);
    for pair in beats.windows(2) {
        let (start, end) = (pair[0], pair[1]);
        if end <= start || start >= onset.len() {
            energies.push(0.0);
            continue;
        }
        let segment = &onset[start..end.min(onset.len())];
        let total: f64 = segment.iter().map(|value| *value as f64).sum();
        energies.push(total / segment.len() as f64);
    }

    let deviation = standard_deviation(&energies);
    if deviation == 0.0 {
        return 4;
    }
    let average = mean(&energies);
    if average <= 0.0 {
        return 4;
    }

    // Concentration des accents : pour chaque mesure candidate, on retient la
    // phase (temps fort) la plus énergétique, avec une préférence légère pour 4.
    let mut best_meter = 4_u8;
    let mut best_score = f64::NEG_INFINITY;
    for candidate in [2_u8, 3, 4] {
        let period = candidate as usize;
        if energies.len() < 2 * period {
            continue;
        }
        let strongest = (0..period)
            .map(|phase| {
                let values: Vec<f64> = energies[phase..].iter().copied().step_by(period).collect();
                mean(&values)
            })
            .fold(f64::NEG_INFINITY, f64::max);
        let preference = if candidate == 4 { 1.05 } else { 1.0 };
        let score = (strongest / average) * preference;
        if score > best_score {
            best_score = score;
            best_meter = candidate;
        }
    }
    best_meter
}

/// Résultat intermédiaire partagé par les fonctions publiques.
struct Analysis {
    onset: Vec<f32>,
    beats: Vec<usize>,
    period: f64,
}

/// Calcule l'enveloppe d'onsets et les beats, ou None si l'audio est inexploitable.
fn analyse(samples: &[f32], sample_rate: u32) -> Option<Analysis> {
    if sample_rate == 0 || samples.len() < (sample_rate as f64 * MIN_DURATION) as usize {
        return None;
    }
    let peak = samples
        .iter()
        .fold(0.0_f32, |best, value| best.max(value.abs()));
    if peak <= SILENCE_PEAK {
        return None;
    }

    let onset = onset_strength(samples);
    if onset.len() < 8 {
        return None;
    }
    let strongest = onset.iter().copied().fold(0.0_f32, f32::max);
    if strongest <= 0.0 {
        return None;
    }

    let period = estimate_period(&onset, sample_rate)?;
    let frames_per_second = sample_rate as f64 / HOP as f64;
    let (beats, period) = choose_level(&onset, period, frames_per_second)?;
    Some(Analysis {
        onset,
        beats,
        period,
    })
}

/// Enveloppe d'onsets : flux spectral positif du spectre en log.
///
/// STFT de 2048 échantillons avec un pas de 512, trames centrées (la trame `i`
/// correspond à l'instant `i * HOP / sample_rate`).
fn onset_strength(samples: &[f32]) -> Vec<f32> {
    let frame_count = 1 + samples.len() / HOP;
    let bins = FFT_SIZE / 2 + 1;
    let mut engine = SpectralFlux::new();
    let mut magnitude = vec![0.0_f32; bins];

    let mut scale = 0.0_f32;
    for frame in 0..frame_count {
        engine.magnitude(samples, frame, &mut magnitude);
        for value in &magnitude {
            scale = scale.max(*value);
        }
    }
    if scale <= 0.0 {
        return vec![0.0; frame_count];
    }

    let gain = LOG_GAMMA / scale;
    let mut onset = Vec::with_capacity(frame_count);
    let mut previous = vec![0.0_f32; bins];
    for frame in 0..frame_count {
        engine.magnitude(samples, frame, &mut magnitude);
        let mut flux = 0.0_f32;
        // Le bin 0 (continu) est ignoré : il ne porte pas d'information d'attaque.
        for bin in 1..bins {
            let value = (1.0 + gain * magnitude[bin]).ln();
            let delta = value - previous[bin];
            if delta > 0.0 {
                flux += delta;
            }
            previous[bin] = value;
        }
        onset.push(flux);
    }
    // Normalisation du même ordre que le score local (max 1, kernel de somme 1)
    // pour que les poids de transition du suivi dynamique restent comparables.
    let strongest = onset.iter().copied().fold(0.0_f32, f32::max);
    if strongest > 0.0 {
        for value in &mut onset {
            *value /= strongest;
        }
    }
    onset
}

/// STFT à fenêtre de Hann, magnitudes conservées.
struct SpectralFlux {
    fft: std::sync::Arc<dyn Fft<f32>>,
    window: Vec<f32>,
    buffer: Vec<Complex32>,
}

impl SpectralFlux {
    fn new() -> Self {
        let mut planner = FftPlanner::<f32>::new();
        let fft = planner.plan_fft_forward(FFT_SIZE);
        let window = (0..FFT_SIZE)
            .map(|index| {
                let phase = std::f32::consts::TAU * index as f32 / (FFT_SIZE - 1) as f32;
                0.5 - 0.5 * phase.cos()
            })
            .collect();
        Self {
            fft,
            window,
            buffer: vec![Complex32::default(); FFT_SIZE],
        }
    }

    fn magnitude(&mut self, samples: &[f32], frame: usize, out: &mut [f32]) {
        let start = frame * HOP;
        let half = FFT_SIZE / 2;
        for index in 0..FFT_SIZE {
            let position = start + index;
            let value = if position < half {
                0.0
            } else {
                let index = position - half;
                samples.get(index).copied().unwrap_or(0.0)
            };
            self.buffer[index] = Complex32::new(value * self.window[index], 0.0);
        }
        self.fft.process(&mut self.buffer);
        for (bin, value) in out.iter_mut().enumerate() {
            *value = self.buffer[bin].norm();
        }
    }
}

/// Période de beat en trames, estimée par autocorrélation corrigée du biais et
/// pondérée par une loi a priori log-normale centrée sur 120 BPM.
fn estimate_period(onset: &[f32], sample_rate: u32) -> Option<f64> {
    let frames_per_second = sample_rate as f64 / HOP as f64;
    let lowest_lag = (frames_per_second * 60.0 / MAX_BPM).max(1.0);
    let highest_lag = (frames_per_second * 60.0 / MIN_BPM).min((onset.len() - 2) as f64);
    if highest_lag <= lowest_lag + 1.0 {
        return None;
    }
    let average = onset.iter().map(|value| *value as f64).sum::<f64>() / onset.len() as f64;
    let centered: Vec<f64> = onset.iter().map(|value| *value as f64 - average).collect();

    let first = lowest_lag.ceil() as usize;
    let last = highest_lag.floor() as usize;
    let mut scores = vec![0.0_f64; last + 2];
    let mut best_lag = first;
    let mut best_score = f64::NEG_INFINITY;
    for lag in first..=last {
        let overlap = centered.len() - lag;
        if overlap == 0 {
            break;
        }
        let mut sum = 0.0;
        for index in 0..overlap {
            sum += centered[index] * centered[index + lag];
        }
        let value = sum / overlap as f64;
        scores[lag] = value;
        let bpm = frames_per_second * 60.0 / lag as f64;
        let prior = (-0.5 * ((bpm / PRIOR_BPM).log2() / PRIOR_STD_OCTAVES).powi(2)).exp();
        let score = value * prior;
        if score > best_score {
            best_score = score;
            best_lag = lag;
        }
    }

    // Interpolation parabolique du pic pour une période non entière.
    let mut period = best_lag as f64;
    if best_lag > first && best_lag < last {
        let (left, center, right) = (scores[best_lag - 1], scores[best_lag], scores[best_lag + 1]);
        let curvature = left - 2.0 * center + right;
        if curvature.abs() > 1e-12 {
            let offset = 0.5 * (left - right) / curvature;
            period += offset.clamp(-0.5, 0.5);
        }
    }
    if period > 0.0 {
        Some(period)
    } else {
        None
    }
}

/// Choisit le niveau d'octave rythmique (moitié, double, tiers, triple de la
/// période estimée) qui capte le plus d'énergie d'onsets, pondéré par une loi a
/// priori resserrée autour de 110 BPM pour éviter la montée à 240 BPM.
fn choose_level(onset: &[f32], base: f64, frames_per_second: f64) -> Option<(Vec<usize>, f64)> {
    let shortest = frames_per_second * 60.0 / MAX_BPM;
    let longest = frames_per_second * 60.0 / MIN_BPM;
    let mut best: Option<(f64, Vec<usize>, f64)> = None;
    for factor in OCTAVE_LEVELS {
        let period = base * factor;
        if period < shortest || period > longest {
            continue;
        }
        let local = smooth(onset, period);
        let beats = trim_beats(track_beats(&local, period), &local);
        if beats.len() < MIN_BEATS {
            continue;
        }
        let capture = capture_score(onset, &beats);
        if capture <= 0.0 {
            continue;
        }
        let bpm = 60.0 * frames_per_second / period;
        let prior =
            (-0.5 * ((bpm / OCTAVE_PRIOR_BPM).log2() / OCTAVE_PRIOR_STD_OCTAVES).powi(2)).exp();
        let score = capture * prior;
        if best
            .as_ref()
            .is_none_or(|(best_score, _, _)| score > *best_score)
        {
            best = Some((score, beats, period));
        }
    }
    best.map(|(_, beats, period)| (beats, period))
}

/// Énergie d'onsets moyenne capturée par les beats (maximum sur ±1 trame pour
/// absorber l'arrondi des positions en trames entières).
fn capture_score(onset: &[f32], beats: &[usize]) -> f64 {
    if beats.is_empty() {
        return 0.0;
    }
    let total: f64 = beats
        .iter()
        .map(|beat| {
            let start = beat.saturating_sub(1);
            let end = (beat + 2).min(onset.len());
            onset[start..end].iter().copied().fold(0.0_f32, f32::max) as f64
        })
        .sum();
    total / beats.len() as f64
}

/// Lissage gaussien de l'enveloppe d'onsets (score local), d'amplitude comparable
/// à celle de l'enveloppe : le noyau est normalisé pour sommer à 1.
fn smooth(onset: &[f32], period: f64) -> Vec<f32> {
    let sigma = (period / 8.0).max(0.5);
    let radius = (period / 2.0).round().max(1.0) as isize;
    let mut kernel = Vec::with_capacity((2 * radius + 1) as usize);
    for offset in -radius..=radius {
        let distance = offset as f64 / sigma;
        kernel.push((-0.5 * distance * distance).exp());
    }
    let total: f64 = kernel.iter().sum();
    for weight in &mut kernel {
        *weight /= total;
    }
    let mut out = vec![0.0_f32; onset.len()];
    for (index, slot) in out.iter_mut().enumerate() {
        let mut sum = 0.0_f64;
        for (tap, weight) in kernel.iter().enumerate() {
            let position = index as isize + tap as isize - radius;
            if position < 0 || position as usize >= onset.len() {
                continue;
            }
            sum += *weight * onset[position as usize] as f64;
        }
        *slot = sum as f32;
    }
    out
}

/// Suivi dynamique des beats (algorithme de librosa.beat.beat_track).
fn track_beats(local: &[f32], period: f64) -> Vec<usize> {
    let length = local.len();
    if length == 0 || period <= 0.0 {
        return Vec::new();
    }
    let shortest = (period * 0.5).round().max(1.0) as usize;
    let longest = (period * 2.0).round().max(shortest as f64 + 1.0) as usize;
    if shortest == 0 || longest == 0 {
        return Vec::new();
    }

    let mut cumscore = vec![0.0_f64; length];
    let mut backlink = vec![-1_i64; length];
    for index in 0..length {
        let mut best = f64::NEG_INFINITY;
        let mut best_index = -1_i64;
        for shift in shortest..=longest {
            if shift > index {
                break;
            }
            let predecessor = index - shift;
            let ratio = shift as f64 / period;
            let weight = (-0.5 * TIGHTNESS * ratio.ln().powi(2)).exp();
            let score = weight + cumscore[predecessor];
            if score > best {
                best = score;
                best_index = predecessor as i64;
            }
        }
        cumscore[index] = local[index] as f64 + if best.is_finite() { best } else { 0.0 };
        backlink[index] = best_index;
    }

    // Dernier beat : trame de score cumulé maximal (la plus précoce en cas d'égalité).
    let mut tail = 0;
    let mut best = f64::NEG_INFINITY;
    for (index, score) in cumscore.iter().enumerate() {
        if *score > best {
            best = *score;
            tail = index;
        }
    }

    let mut beats = Vec::new();
    let mut cursor = tail as i64;
    while cursor >= 0 {
        beats.push(cursor as usize);
        cursor = backlink[cursor as usize];
    }
    beats.reverse();
    beats
}

/// Retire les beats hors de la zone porteuse d'onsets (silences de début et fin).
fn trim_beats(beats: Vec<usize>, local: &[f32]) -> Vec<usize> {
    let strongest = local.iter().copied().fold(0.0_f32, f32::max);
    if strongest <= 0.0 {
        return Vec::new();
    }
    let threshold = strongest * 0.01;
    let first = local.iter().position(|value| *value > threshold);
    let last = local.iter().rposition(|value| *value > threshold);
    match (first, last) {
        (Some(first), Some(last)) => beats
            .into_iter()
            .filter(|beat| *beat >= first && *beat <= last)
            .collect(),
        _ => Vec::new(),
    }
}

/// Tempo moyen d'une grille de beats (BPM), None si elle est dégénérée.
fn grid_bpm(beats: &[f64]) -> Option<f64> {
    if beats.len() < 2 {
        return None;
    }
    let span = beats[beats.len() - 1] - beats[0];
    if span <= 0.0 {
        return None;
    }
    Some(60.0 * (beats.len() - 1) as f64 / span)
}

fn mean(values: &[f64]) -> f64 {
    if values.is_empty() {
        return 0.0;
    }
    values.iter().sum::<f64>() / values.len() as f64
}

fn standard_deviation(values: &[f64]) -> f64 {
    if values.is_empty() {
        return 0.0;
    }
    let average = mean(values);
    let variance = values
        .iter()
        .map(|value| (value - average).powi(2))
        .sum::<f64>()
        / values.len() as f64;
    variance.sqrt()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn resample_doubles_length() {
        let samples: Vec<f32> = (0..100).map(|index| index as f32 / 100.0).collect();
        let out = resample_linear(&samples, 22_050, 44_100);
        assert_eq!(out.len(), 200);
        assert!((out[0] - samples[0]).abs() < 1e-6);
    }

    #[test]
    fn onset_strength_peaks_on_impulse() {
        let mut samples = vec![0.0_f32; 22_050];
        samples[11_025] = 1.0;
        let onset = onset_strength(&samples);
        let strongest = onset
            .iter()
            .enumerate()
            .max_by(|a, b| a.1.partial_cmp(b.1).unwrap())
            .map(|(index, _)| index)
            .unwrap();
        // La trame la plus forte est celle qui contient l'impulsion (trame 21).
        let expected = 11_025 / HOP;
        assert!(
            strongest.abs_diff(expected) <= 2,
            "{strongest} vs {expected}"
        );
    }

    /// Trames par seconde à 22050 Hz.
    fn frames_per_second() -> f64 {
        22_050.0 / HOP as f64
    }

    /// Période de référence : 120 BPM à 22050 Hz (21,53 trames).
    fn reference_period() -> f64 {
        frames_per_second() * 60.0 / 120.0
    }

    /// Enveloppe d'onsets synthétique : impulsions espacées de `spacing` trames,
    /// d'amplitudes cycliques `heights`.
    fn spike_envelope(length: usize, spacing: f64, heights: &[f32]) -> Vec<f32> {
        let mut onset = vec![0.0_f32; length];
        let mut position = 0.0_f64;
        let mut index = 0;
        while (position.round() as usize) < length {
            onset[position.round() as usize] = heights[index % heights.len()];
            index += 1;
            position += spacing;
        }
        onset
    }

    /// Le niveau choisi doit être celui de 21,53 trames (120 BPM).
    fn assert_chosen_level(base: f64, spacing: f64, heights: &[f32], label: &str) {
        let onset = spike_envelope(900, spacing, heights);
        let (beats, period) =
            choose_level(&onset, base, frames_per_second()).expect("niveau choisi");
        let target = reference_period();
        assert!(
            (period - target).abs() < 0.6,
            "{label} : période {period} au lieu de {target}"
        );
        let mut intervals: Vec<f64> = beats
            .windows(2)
            .map(|pair| (pair[1] - pair[0]) as f64)
            .collect();
        assert!(intervals.len() >= 8, "{label} : {} beats", beats.len());
        intervals.sort_by(|a, b| a.partial_cmp(b).unwrap());
        let median = intervals[intervals.len() / 2];
        assert!(
            (median - target).abs() < 1.5,
            "{label} : intervalle médian {median} au lieu de {target}"
        );
    }

    #[test]
    fn octave_level_kept_at_unity() {
        // Clics à 120 BPM : la période de l'autocorrélation est déjà bonne.
        let target = reference_period();
        assert_chosen_level(target, target, &[1.0], "niveau ×1");
    }

    #[test]
    fn octave_level_doubled_on_subdivision() {
        // Clics à 240 BPM accentués toutes les deux impulsions : le tempo est 120.
        let target = reference_period();
        assert_chosen_level(
            target / 2.0,
            target / 2.0,
            &[1.0, 0.4],
            "niveau ×2 accentué",
        );
        // Sans accent, la loi a priori évite quand même de monter à 240 BPM.
        assert_chosen_level(target / 2.0, target / 2.0, &[1.0], "niveau ×2 uniforme");
    }

    #[test]
    fn octave_level_halved_when_base_is_slow() {
        // Autocorrélation sur une période deux fois trop longue (60 BPM).
        let target = reference_period();
        assert_chosen_level(target * 2.0, target, &[1.0], "niveau ÷2");
    }

    #[test]
    fn octave_level_third_when_base_is_three_times_slower() {
        let target = reference_period();
        assert_chosen_level(target * 3.0, target, &[1.0], "niveau ÷3");
    }

    #[test]
    fn octave_level_tripled_when_base_is_three_times_faster() {
        let target = reference_period();
        assert_chosen_level(target / 3.0, target, &[1.0], "niveau ×3");
    }
}

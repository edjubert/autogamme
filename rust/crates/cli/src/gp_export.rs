//! Export d'une génération (`tablature.json` + `manifest.json`) en Guitar Pro 5.
//!
//! Le `.gp5` est écrit avec le crate `guitarpro` vendorisé (correctif
//! int-size-string), puis relu avec le même crate : un écart entre le document et
//! la relecture fait échouer l'export au lieu de produire un fichier faux.

use std::collections::BTreeMap;
use std::fs;
use std::path::{Path, PathBuf};

use anyhow::{bail, Context, Result};
use auto_sheet_model::{
    Manifest, TabDocument, TabDocumentNote, Tuning, CELLS_PER_BEAT, MAX_FRET, STANDARD_TUNING,
};
use guitarpro::audio::midi::MidiChannel;
use guitarpro::model::legacy::effects::HarmonicEffect;
use guitarpro::model::legacy::enums::{HarmonicType, MeasureClef, NoteType};
use guitarpro::model::legacy::key_signature::{Duration, DURATION_QUARTER_TIME};
use guitarpro::model::legacy::note::NoteEffect;
use guitarpro::model::legacy::song::Song;
use guitarpro::model::legacy::track::Track;
use guitarpro::{Beat, Measure, MeasureHeader, Note, TimeSignature, Voice};

use crate::gp;

/// Version Guitar Pro écrite : 5.1.0.
const GP5_VERSION: (u8, u8, u8) = (5, 1, 0);

/// Frettes déclarées dans la piste.
const FRET_COUNT: u8 = MAX_FRET as u8;

/// Programme MIDI « guitare classique » (0-indexé), comme le moteur auto_sheet.
const GUITAR_PROGRAM: i32 = 24;

/// Nombre de cordes du moteur, de la plus grave à la plus aiguë.
const STRING_COUNT: usize = 6;

/// Hauteur MIDI maximale, borne de l'octet écrit dans `Track::strings`.
const MAX_PITCH: i32 = 127;

/// Durée d'une case (double croche) en ticks Guitar Pro.
const CELL_TICKS: i64 = DURATION_QUARTER_TIME / CELLS_PER_BEAT;

/// Ce que l'export a écrit, confirmé par la relecture du fichier produit.
#[derive(Debug, Clone, PartialEq)]
pub struct GpExport {
    pub path: PathBuf,
    pub bar_count: usize,
    pub note_count: usize,
    pub tempo: i16,
    pub tuning: Tuning,
}

/// Une note relue dans le fichier, replacée sur la grille du document.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct RetrievedNote {
    pub cell: i64,
    pub string: usize,
    pub fret: i32,
    pub harmonic: bool,
}

/// Relecture d'un `.gp5` : ce que le fichier contient réellement.
#[derive(Debug, Clone, PartialEq)]
struct RoundTrip {
    tuning: Tuning,
    beats_per_bar: u8,
    tempo: i16,
    bar_count: usize,
    notes: Vec<RetrievedNote>,
}

/// Écrit la génération `directory` en `.gp5` dans `output`, puis vérifie le
/// fichier produit.
pub fn export(directory: &Path, output: &Path) -> Result<GpExport> {
    if !directory.is_dir() {
        bail!(
            "génération introuvable : {} n'est pas un dossier",
            directory.display()
        );
    }
    check_output(output)?;
    let document = read_document(directory)?;
    let manifest = read_manifest(directory);
    let title = title_for(directory, manifest.as_ref());
    let tempo = tempo_for(&document, manifest.as_ref());

    let song = build_song(&document, &title, tempo);
    let bytes = song
        .write(GP5_VERSION, None)
        .context("sérialisation Guitar Pro 5")?;
    // La vérification précède l'écriture : un fichier faux n'atteint jamais le
    // disque.
    let trip = read_back(&bytes, cells_per_bar(&document))?;
    check(&document, tempo, &trip)?;
    write_file(output, &bytes)?;

    Ok(GpExport {
        path: output.to_path_buf(),
        bar_count: trip.bar_count,
        note_count: trip.notes.len(),
        tempo: trip.tempo,
        tuning: trip.tuning,
    })
}

/// Lit et contrôle le document éditable d'une génération.
fn read_document(directory: &Path) -> Result<TabDocument> {
    let path = directory.join("tablature.json");
    let raw = fs::read(&path).with_context(|| {
        format!(
            "tablature.json introuvable dans {} : lancez d'abord une génération",
            directory.display()
        )
    })?;
    let document: TabDocument = serde_json::from_slice(&raw)
        .with_context(|| format!("JSON invalide dans {}", path.display()))?;
    validate(&document, &path)?;
    Ok(document)
}

/// Refuse un document que le format Guitar Pro ne peut pas représenter.
fn validate(document: &TabDocument, path: &Path) -> Result<()> {
    if document.tuning.len() != STRING_COUNT {
        bail!(
            "{} : accordage à {STRING_COUNT} cordes attendu, {} trouvés",
            path.display(),
            document.tuning.len()
        );
    }
    for pitch in &document.tuning {
        if !(0..=MAX_PITCH).contains(pitch) {
            bail!("{} : hauteur {pitch} hors bornes MIDI", path.display());
        }
    }
    for note in &document.notes {
        if note.cell < 0 {
            bail!("{} : cellule {} négative", path.display(), note.cell);
        }
        if note.string >= STRING_COUNT {
            bail!(
                "{} : corde {} hors instrument (cellule {})",
                path.display(),
                note.string,
                note.cell
            );
        }
        if !(0..=MAX_FRET).contains(&note.fret) {
            bail!(
                "{} : frette {} hors bornes (cellule {})",
                path.display(),
                note.fret,
                note.cell
            );
        }
    }
    Ok(())
}

/// Le manifeste n'est qu'une source de titre et de tempo : absent ou illisible,
/// l'export continue avec les valeurs de repli.
fn read_manifest(directory: &Path) -> Option<Manifest> {
    let raw = fs::read(directory.join("manifest.json")).ok()?;
    serde_json::from_slice(&raw).ok()
}

fn title_for(directory: &Path, manifest: Option<&Manifest>) -> String {
    manifest
        .map(|manifest| manifest.title.trim())
        .filter(|title| !title.is_empty())
        .map(str::to_owned)
        .or_else(|| {
            directory
                .file_name()
                .map(|name| name.to_string_lossy().to_string())
        })
        .unwrap_or_else(|| "auto_sheet".to_owned())
}

/// Tempo du manifeste, puis de la durée de case, puis 120 BPM.
fn tempo_for(document: &TabDocument, manifest: Option<&Manifest>) -> i16 {
    let bpm = manifest
        .and_then(|manifest| manifest.bpm)
        .filter(|bpm| *bpm > 0.0)
        .or_else(|| {
            let cell_ms = manifest
                .map(|manifest| manifest.cell_ms)
                .or(document.cell_ms);
            cell_ms
                .filter(|cell_ms| *cell_ms > 0.0)
                .map(|cell_ms| 60_000.0 / (cell_ms * CELLS_PER_BEAT as f64))
        })
        .unwrap_or(gp::DEFAULT_BPM);
    bpm.round().clamp(1.0, f64::from(i16::MAX)) as i16
}

/// Refuse une sortie qui ne serait pas un `.gp5``.
fn check_output(output: &Path) -> Result<()> {
    let extension = output
        .extension()
        .map(|value| value.to_string_lossy().to_ascii_lowercase())
        .unwrap_or_default();
    if extension != "gp5" {
        bail!("{} : --gp-out attend un fichier .gp5", output.display());
    }
    if output.is_dir() {
        bail!(
            "{} : --gp-out attend un fichier, pas un dossier",
            output.display()
        );
    }
    Ok(())
}

fn write_file(output: &Path, bytes: &[u8]) -> Result<()> {
    if let Some(parent) = output.parent() {
        if !parent.as_os_str().is_empty() {
            fs::create_dir_all(parent)
                .with_context(|| format!("création de {}", parent.display()))?;
        }
    }
    fs::write(output, bytes).with_context(|| format!("écriture de {}", output.display()))
}

/// Nombre de doubles croches d'une mesure.
fn cells_per_bar(document: &TabDocument) -> i64 {
    i64::from(beats_per_bar(document)) * CELLS_PER_BEAT
}

fn beats_per_bar(document: &TabDocument) -> u8 {
    document
        .beats_per_bar
        .unwrap_or(gp::DEFAULT_BEATS_PER_BAR)
        .clamp(1, 16)
}

/// Mesures couvertes par les notes : 16 cases pour une mesure 4/4.
fn bar_count(document: &TabDocument) -> i64 {
    let cells = cells_per_bar(document);
    let used = document
        .notes
        .iter()
        .map(|note| note.cell + 1)
        .max()
        .unwrap_or(0);
    ((used + cells - 1) / cells).max(1)
}

/// Notes groupées par case absolue, dans l'ordre du document.
fn notes_by_cell(document: &TabDocument) -> BTreeMap<i64, Vec<&TabDocumentNote>> {
    let mut map: BTreeMap<i64, Vec<&TabDocumentNote>> = BTreeMap::new();
    for note in &document.notes {
        map.entry(note.cell).or_default().push(note);
    }
    map
}

/// Construit l'arbre `Song` du crate depuis le document éditable.
fn build_song(document: &TabDocument, title: &str, tempo: i16) -> Song {
    let cells = cells_per_bar(document);
    let measure_ticks = cells * CELL_TICKS;
    let bars = bar_count(document);
    let beats = beats_per_bar(document);

    let mut song = Song::default();
    song.name = title.to_owned();
    song.tempo = tempo;

    for bar in 0..bars {
        song.measure_headers.push(MeasureHeader {
            number: (bar + 1) as u16,
            start: bar * measure_ticks,
            time_signature: signature(beats),
            ..MeasureHeader::default()
        });
    }

    let mut track = Track {
        number: 1,
        name: title.to_owned(),
        short_name: title.chars().take(8).collect(),
        channel_index: 0,
        fret_count: FRET_COUNT,
        strings: strings_from_tuning(&document.tuning),
        ..Track::default()
    };
    song.channels.push(MidiChannel {
        instrument: GUITAR_PROGRAM,
        ..MidiChannel::default()
    });

    let by_cell = notes_by_cell(document);
    for bar in 0..bars {
        let mut voice = Voice {
            measure_index: bar as i16,
            ..Voice::default()
        };
        for cell_in_bar in 0..cells {
            let cell = bar * cells + cell_in_bar;
            // Une case par temps de durée 1/16 : la grille du document est
            // uniforme, les silences sont des temps sans note.
            voice.beats.push(Beat {
                notes: by_cell
                    .get(&cell)
                    .map(|notes| notes.iter().map(|note| gp_note(note)).collect())
                    .unwrap_or_default(),
                duration: sixteenth(),
                ..Beat::default()
            });
        }
        track.measures.push(Measure {
            number: (bar + 1) as usize,
            start: bar * measure_ticks,
            header_index: bar as usize,
            track_index: 0,
            clef: MeasureClef::Treble,
            time_signature: signature(beats),
            voices: vec![voice],
            ..Measure::default()
        });
    }
    song.tracks.push(track);
    song
}

fn signature(beats: u8) -> TimeSignature {
    TimeSignature {
        numerator: beats as i8,
        denominator: Duration {
            value: 4,
            ..Duration::default()
        },
        // GP5 lit et écrit toujours quatre octets de beams, quelle que soit la
        // métrique : une liste plus courte décalerait tout le reste du fichier.
        beams: TimeSignature::default().beams,
    }
}

fn sixteenth() -> Duration {
    Duration {
        value: 16,
        ..Duration::default()
    }
}

fn gp_note(note: &TabDocumentNote) -> Note {
    Note {
        value: note.fret as i16,
        // Guitar Pro numérote les cordes de 1 (la plus aiguë) à 6 (la plus grave).
        string: STRING_COUNT as i8 - note.string as i8,
        kind: NoteType::Normal,
        effect: if note.harmonic {
            NoteEffect {
                harmonic: Some(HarmonicEffect {
                    kind: HarmonicType::Natural,
                    ..HarmonicEffect::default()
                }),
                ..NoteEffect::default()
            }
        } else {
            NoteEffect::default()
        },
        ..Note::default()
    }
}

/// `tuning` va de la corde grave à l'aiguë, `Track::strings` de l'aiguë à la grave.
fn strings_from_tuning(tuning: &[i32]) -> Vec<(i8, i8)> {
    tuning
        .iter()
        .rev()
        .enumerate()
        .map(|(index, pitch)| ((index + 1) as i8, *pitch as i8))
        .collect()
}

/// Relit les octets produits et reconstruit notes, accordage et métadonnées.
fn read_back(bytes: &[u8], cells: i64) -> Result<RoundTrip> {
    let mut song = Song::default();
    song.read_gp5(bytes).context("relecture Guitar Pro 5")?;
    let track = song
        .tracks
        .first()
        .context("aucune piste dans le fichier relu")?;
    let measure_ticks = cells * CELL_TICKS;

    let mut notes = Vec::new();
    for (bar, measure) in track.measures.iter().enumerate() {
        let Some(voice) = measure.voices.first() else {
            continue;
        };
        let mut ticks = 0i64;
        for beat in &voice.beats {
            let cell = (bar as i64 * measure_ticks + ticks) / CELL_TICKS;
            for note in &beat.notes {
                if note.kind == NoteType::Rest || note.string < 1 {
                    continue;
                }
                notes.push(RetrievedNote {
                    cell,
                    string: STRING_COUNT.saturating_sub(note.string as usize),
                    fret: i32::from(note.value),
                    harmonic: note.effect.harmonic.is_some(),
                });
            }
            ticks += gp::beat_ticks(&beat.duration);
        }
    }

    Ok(RoundTrip {
        tuning: gp::tuning_from_strings(&track.strings)?,
        beats_per_bar: song
            .measure_headers
            .first()
            .map(|header| header.time_signature.numerator as u8)
            .unwrap_or(0),
        tempo: song.tempo,
        bar_count: track.measures.len(),
        notes,
    })
}

/// Confronte la relecture au document d'origine et refuse tout écart.
fn check(document: &TabDocument, tempo: i16, trip: &RoundTrip) -> Result<()> {
    let mut tuning = STANDARD_TUNING;
    for (slot, pitch) in tuning.iter_mut().zip(document.tuning.iter()) {
        *slot = *pitch;
    }

    let mut expected: Vec<RetrievedNote> = document
        .notes
        .iter()
        .map(|note| RetrievedNote {
            cell: note.cell,
            string: note.string,
            fret: note.fret,
            harmonic: note.harmonic,
        })
        .collect();
    let mut actual = trip.notes.clone();
    expected.sort_by_key(|note| (note.cell, note.string));
    actual.sort_by_key(|note| (note.cell, note.string));

    let mut problems = Vec::new();
    if trip.bar_count != bar_count(document) as usize {
        problems.push(format!(
            "mesures : attendu {}, relu {}",
            bar_count(document),
            trip.bar_count
        ));
    }
    if trip.tuning != tuning {
        problems.push(format!(
            "accordage : attendu {tuning:?}, relu {:?}",
            trip.tuning
        ));
    }
    let expected_beats = beats_per_bar(document);
    if trip.beats_per_bar != expected_beats {
        problems.push(format!(
            "métrique : attendu {expected_beats}/4, relu {}/4",
            trip.beats_per_bar
        ));
    }
    if trip.tempo != tempo {
        problems.push(format!("tempo : attendu {tempo}, relu {}", trip.tempo));
    }
    if trip.notes.len() != expected.len() || actual != expected {
        let missing: Vec<_> = expected
            .iter()
            .filter(|note| !actual.contains(note))
            .collect();
        let extra: Vec<_> = actual
            .iter()
            .filter(|note| !expected.contains(note))
            .collect();
        if missing.is_empty() && extra.is_empty() {
            problems.push("notes relues dans un ordre différent".to_owned());
        } else {
            if !missing.is_empty() {
                problems.push(format!("notes perdues : {missing:?}"));
            }
            if !extra.is_empty() {
                problems.push(format!("notes en trop : {extra:?}"));
            }
        }
    }

    if problems.is_empty() {
        Ok(())
    } else {
        bail!(
            "fichier GP5 relu avec {} écart(s) : {}",
            problems.len(),
            problems.join(" ; ")
        )
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Document de test : accord, harmonique et métrique 3/4.
    const DOCUMENT: &str = r#"{
        "tuning": [38, 45, 50, 55, 59, 64],
        "beatsPerBar": 3,
        "cellMs": 250.0,
        "notes": [
            {"cell": 0, "string": 0, "fret": 2},
            {"cell": 0, "string": 5, "fret": 3},
            {"cell": 5, "string": 2, "fret": 7, "harmonic": true},
            {"cell": 11, "string": 4, "fret": 12}
        ]
    }"#;

    /// Même document sans durée de case : le tempo doit tomber sur 120 BPM.
    const DOCUMENT_SANS_TEMPO: &str = r#"{
        "tuning": [40, 45, 50, 55, 59, 64],
        "notes": [{"cell": 0, "string": 0, "fret": 2}]
    }"#;

    fn manifest_json(bpm: f64) -> String {
        format!(
            r#"{{"source":"fixture","title":"Fixture export","createdAt":"2026-01-01T00:00:00Z","files":{{"midi":"transcription.mid","musicxml":"partition.musicxml","tab":"tablature.tab"}},"cellMs":250.0,"noteCount":4,"bpm":{bpm}}}"#
        )
    }

    fn repo_fixture() -> String {
        let path =
            Path::new(env!("CARGO_MANIFEST_DIR")).join("../../fixtures/expected_tablature.json");
        fs::read_to_string(path).expect("fixture lisible")
    }

    fn generation(tab: &str, manifest: Option<&str>) -> tempfile::TempDir {
        let directory = tempfile::tempdir().unwrap();
        fs::write(directory.path().join("tablature.json"), tab).unwrap();
        if let Some(manifest) = manifest {
            fs::write(directory.path().join("manifest.json"), manifest).unwrap();
        }
        directory
    }

    #[test]
    fn exports_the_generation_fixture() {
        let directory = generation(&repo_fixture(), Some(&manifest_json(100.0)));
        let out = directory.path().join("fixture.gp5");
        let written = export(directory.path(), &out).expect("export de la fixture");

        assert_eq!(written.path, out);
        assert_eq!(written.bar_count, 2);
        assert_eq!(written.note_count, 6);
        assert_eq!(written.tempo, 100);
        assert_eq!(written.tuning, [40, 45, 50, 55, 59, 64]);

        // Relecture indépendante du fichier produit, avec le même crate.
        let bytes = fs::read(&out).expect("fichier écrit");
        assert!(
            String::from_utf8_lossy(&bytes[..31]).contains("FICHIER GUITAR PRO v5"),
            "en-tête GP5 attendu"
        );
        let mut song = Song::default();
        song.read_gp5(&bytes).expect("GP5 relu");
        assert_eq!(song.name, "Fixture export");
        assert_eq!(song.tempo, 100);
        assert_eq!(song.tracks.len(), 1);
        let track = &song.tracks[0];
        assert!(!track.percussion_track);
        assert_eq!(track.measures.len(), 2);
        assert_eq!(track.strings.len(), 6);
        let notes: usize = track
            .measures
            .iter()
            .flat_map(|measure| &measure.voices)
            .flat_map(|voice| &voice.beats)
            .map(|beat| beat.notes.len())
            .sum();
        assert_eq!(notes, 6);
    }

    #[test]
    fn keeps_chords_harmonics_and_meter() {
        let directory = generation(DOCUMENT, Some(&manifest_json(90.0)));
        let out = directory.path().join("document.gp5");
        let written = export(directory.path(), &out).expect("export du document");

        assert_eq!(written.bar_count, 1);
        assert_eq!(written.note_count, 4);
        assert_eq!(written.tempo, 90);
        assert_eq!(written.tuning, [38, 45, 50, 55, 59, 64]);

        let bytes = fs::read(&out).unwrap();
        let trip = read_back(&bytes, 12).expect("relecture");
        assert_eq!(trip.beats_per_bar, 3);
        assert_eq!(trip.tempo, 90);
        let mut found = trip.notes;
        found.sort_by_key(|note| (note.cell, note.string));
        assert_eq!(
            found,
            vec![
                RetrievedNote {
                    cell: 0,
                    string: 0,
                    fret: 2,
                    harmonic: false
                },
                RetrievedNote {
                    cell: 0,
                    string: 5,
                    fret: 3,
                    harmonic: false
                },
                RetrievedNote {
                    cell: 5,
                    string: 2,
                    fret: 7,
                    harmonic: true
                },
                RetrievedNote {
                    cell: 11,
                    string: 4,
                    fret: 12,
                    harmonic: false
                },
            ]
        );
    }

    #[test]
    fn falls_back_to_120_bpm_without_tempo() {
        let directory = generation(DOCUMENT_SANS_TEMPO, None);
        let out = directory.path().join("sans-tempo.gp5");
        let written = export(directory.path(), &out).expect("export sans tempo");
        assert_eq!(written.tempo, 120);
        assert_eq!(written.note_count, 1);
        // Sans manifeste, le titre vient du nom du dossier de génération.
        let mut song = Song::default();
        song.read_gp5(&fs::read(&out).unwrap()).unwrap();
        assert_eq!(
            song.name,
            directory.path().file_name().unwrap().to_string_lossy()
        );
    }

    #[test]
    fn refuses_a_generation_without_tablature() {
        let directory = tempfile::tempdir().unwrap();
        let out = directory.path().join("sortie.gp5");
        let error = export(directory.path(), &out).unwrap_err().to_string();
        assert!(error.contains("tablature.json"), "{error}");
        assert!(!out.exists());
    }

    #[test]
    fn refuses_an_output_that_is_not_gp5() {
        let directory = generation(DOCUMENT, Some(&manifest_json(100.0)));
        let out = directory.path().join("sortie.mid");
        let error = export(directory.path(), &out).unwrap_err().to_string();
        assert!(error.contains(".gp5"), "{error}");
    }

    #[test]
    fn refuses_a_missing_directory() {
        let directory = tempfile::tempdir().unwrap();
        let source = directory.path().join("absente");
        let out = directory.path().join("sortie.gp5");
        let error = export(&source, &out).unwrap_err().to_string();
        assert!(error.contains("n'est pas un dossier"), "{error}");
    }

    #[test]
    fn refuses_a_document_that_is_not_six_strings() {
        let directory = generation(r#"{"tuning":[40,45,50,55,59],"notes":[]}"#, None);
        let out = directory.path().join("sortie.gp5");
        let error = export(directory.path(), &out).unwrap_err().to_string();
        assert!(error.contains("accordage"), "{error}");
    }
}

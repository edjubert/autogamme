//! Écriture d'un `.gp5` depuis un [`TabDocument`], puis relecture pour le round-trip.

use anyhow::{Context, Result, bail};
use guitarpro::audio::midi::MidiChannel;
use guitarpro::model::legacy::effects::HarmonicEffect;
use guitarpro::model::legacy::enums::{HarmonicType, MeasureClef, NoteType};
use guitarpro::model::legacy::key_signature::{Duration, TimeSignature};
use guitarpro::model::legacy::note::NoteEffect;
use guitarpro::model::legacy::song::Song;
use guitarpro::model::legacy::track::Track;
use guitarpro::{Beat, Measure, MeasureHeader, Note, Voice};

use crate::tabdoc::{CELL_TICKS, QUARTER_TICKS, TabDocument};

/// Version Guitar Pro écrite : 5.1.0.
pub const GP5_VERSION: (u8, u8, u8) = (5, 1, 0);

/// Numéro de frette maximale déclarée dans la piste.
const FRET_COUNT: u8 = 24;

/// Programme MIDI « guitare classique » (0-indexé), comme le moteur auto_sheet.
const GUITAR_PROGRAM: i32 = 24;

/// Une note relue dans le fichier, replacée sur la grille du document.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct RetrievedNote {
    pub cell: i64,
    pub string: usize,
    pub fret: i32,
    pub harmonic: bool,
}

/// Ce que la relecture d'un `.gp5` confirme du document d'origine.
#[derive(Debug, Clone, PartialEq)]
pub struct RoundTrip {
    pub title: String,
    pub track_name: String,
    pub tuning: Vec<i32>,
    pub beats_per_bar: u8,
    pub tempo: i16,
    pub bar_count: usize,
    pub notes: Vec<RetrievedNote>,
}

/// Construit l'arbre `Song` du crate depuis le document éditable.
pub fn build_song(doc: &TabDocument, title: &str) -> Song {
    let cells_per_bar = doc.cells_per_bar();
    let measure_ticks = cells_per_bar * CELL_TICKS;
    let bar_count = doc.bar_count();

    let mut song = Song::default();
    song.name = title.to_owned();
    song.artist = String::new();
    song.tempo = doc.bpm().round().clamp(1.0, f64::from(i16::MAX)) as i16;
    song.version.number = GP5_VERSION;

    // En-têtes de mesures : 4/4 (ou beatsPerBar/4), démarrant à 0 puis bout à bout.
    for bar in 0..bar_count {
        song.measure_headers.push(MeasureHeader {
            number: (bar + 1) as u16,
            start: bar * measure_ticks,
            tempo: 0,
            time_signature: TimeSignature {
                numerator: doc.beats_per_bar() as i8,
                denominator: Duration {
                    value: 4,
                    ..Duration::default()
                },
                beams: beams_for(doc.beats_per_bar()),
            },
            ..MeasureHeader::default()
        });
    }

    let mut track = Track {
        number: 1,
        name: title.to_owned(),
        short_name: title.chars().take(8).collect(),
        channel_index: 0,
        fret_count: FRET_COUNT,
        strings: strings_from_tuning(&doc.tuning),
        ..Track::default()
    };
    song.channels.push(MidiChannel {
        instrument: GUITAR_PROGRAM,
        ..Default::default()
    });

    let by_cell = doc.notes_by_cell();
    for bar in 0..bar_count {
        let mut voice = Voice {
            measure_index: bar as i16,
            ..Voice::default()
        };
        for cell_in_bar in 0..cells_per_bar {
            let cell = bar * cells_per_bar + cell_in_bar;
            voice.beats.push(match by_cell.get(&cell) {
                Some(notes) => Beat {
                    notes: notes
                        .iter()
                        .map(|note| gp_note(note.string, note.fret, note.harmonic))
                        .collect(),
                    duration: sixteenth(),
                    ..Beat::default()
                },
                // Case vide : temps sans note, lu comme un silence.
                None => Beat {
                    notes: Vec::new(),
                    duration: sixteenth(),
                    ..Beat::default()
                },
            });
        }
        track.measures.push(Measure {
            number: (bar + 1) as usize,
            start: bar * measure_ticks,
            header_index: bar as usize,
            track_index: 0,
            clef: MeasureClef::Treble,
            time_signature: TimeSignature {
                numerator: doc.beats_per_bar() as i8,
                denominator: Duration {
                    value: 4,
                    ..Duration::default()
                },
                beams: beams_for(doc.beats_per_bar()),
            },
            voices: vec![voice],
            ..Measure::default()
        });
    }
    song.tracks.push(track);
    song
}

/// Sérialise la chanson en `.gp5` et l'écrit sur disque.
pub fn write_gp5(song: &Song, path: &str) -> Result<Vec<u8>> {
    let bytes = song
        .write(GP5_VERSION, None)
        .context("sérialisation Guitar Pro 5")?;
    if let Some(parent) = std::path::Path::new(path).parent() {
        if !parent.as_os_str().is_empty() {
            std::fs::create_dir_all(parent)
                .with_context(|| format!("création de {}", parent.display()))?;
        }
    }
    std::fs::write(path, &bytes).with_context(|| format!("écriture de {path}"))?;
    Ok(bytes)
}

/// Relit les octets produits et reconstruit notes, accordage et métadonnées.
pub fn read_back(bytes: &[u8], cells_per_bar: i64) -> Result<RoundTrip> {
    let mut song = Song::default();
    song.read_gp5(bytes).context("relecture Guitar Pro 5")?;
    let track = song
        .tracks
        .first()
        .context("aucune piste dans le fichier relu")?;
    let measure_ticks = cells_per_bar * CELL_TICKS;

    let mut notes = Vec::new();
    for (bar, measure) in track.measures.iter().enumerate() {
        let voice = match measure.voices.first() {
            Some(voice) => voice,
            None => continue,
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
                    string: 6usize.saturating_sub(note.string as usize),
                    fret: i32::from(note.value),
                    harmonic: note.effect.harmonic.is_some(),
                });
            }
            ticks += beat_ticks(beat);
        }
    }
    notes.sort_by_key(|note| (note.cell, note.string));

    Ok(RoundTrip {
        title: song.name.clone(),
        track_name: track.name.clone(),
        tuning: tuning_from_strings(&track.strings),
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

fn gp_note(string: usize, fret: i32, harmonic: bool) -> Note {
    Note {
        value: fret as i16,
        // Guitar Pro numérote les cordes de 1 (la plus aiguë) à 6 (la plus grave).
        string: (6 - string) as i8,
        kind: NoteType::Normal,
        effect: if harmonic {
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

fn sixteenth() -> Duration {
    Duration {
        value: 16,
        ..Duration::default()
    }
}

fn beams_for(beats_per_bar: u8) -> Vec<u8> {
    let per_beat = match beats_per_bar {
        2 | 4 => 2,
        8 => 3,
        _ => 1,
    };
    vec![per_beat; beats_per_bar as usize]
}

/// `tuning` va de la corde grave à l'aiguë, `Track::strings` de l'aiguë à la grave.
fn strings_from_tuning(tuning: &[i32]) -> Vec<(i8, i8)> {
    tuning
        .iter()
        .rev()
        .enumerate()
        .map(|(index, value)| ((index + 1) as i8, *value as i8))
        .collect()
}

fn tuning_from_strings(strings: &[(i8, i8)]) -> Vec<i32> {
    let mut ordered = strings.to_vec();
    ordered.sort_by_key(|(number, _)| *number);
    ordered
        .iter()
        .rev()
        .map(|(_, pitch)| i32::from(*pitch))
        .collect()
}

/// Durée d'un temps en ticks, sans dépendre de l'API interne du crate.
fn beat_ticks(beat: &Beat) -> i64 {
    let value = i64::from(beat.duration.value.max(1));
    let mut ticks = QUARTER_TICKS * 4 / value;
    if beat.duration.dotted {
        ticks += ticks / 2;
    }
    if beat.duration.double_dotted {
        ticks += ticks / 2;
    }
    // Triolets : `tuplet_times` notes pour `tuplet_enters` de la durée écrite.
    if beat.duration.tuplet_times > 1 {
        ticks = ticks * i64::from(beat.duration.tuplet_enters.max(1))
            / i64::from(beat.duration.tuplet_times);
    }
    ticks
}

/// Vérifie le round-trip et renvoie la liste des écarts.
pub fn check(doc: &TabDocument, trip: &RoundTrip) -> Vec<String> {
    let mut problems = Vec::new();
    if trip.bar_count != doc.bar_count() as usize {
        problems.push(format!(
            "mesures : attendu {}, relu {}",
            doc.bar_count(),
            trip.bar_count
        ));
    }
    if trip.tuning != doc.tuning {
        problems.push(format!(
            "accordage : attendu {:?}, relu {:?}",
            doc.tuning, trip.tuning
        ));
    }
    if trip.beats_per_bar != doc.beats_per_bar() {
        problems.push(format!(
            "métrique : attendu {}/4, relu {}/4",
            doc.beats_per_bar(),
            trip.beats_per_bar
        ));
    }
    let expected_tempo = doc.bpm().round() as i16;
    if trip.tempo != expected_tempo {
        problems.push(format!(
            "tempo : attendu {expected_tempo}, relu {}",
            trip.tempo
        ));
    }
    let mut expected: Vec<RetrievedNote> = doc
        .notes
        .iter()
        .map(|note| RetrievedNote {
            cell: note.cell,
            string: note.string,
            fret: note.fret,
            harmonic: note.harmonic,
        })
        .collect();
    expected.sort_by_key(|note| (note.cell, note.string));
    if expected != trip.notes {
        let missing: Vec<_> = expected
            .iter()
            .filter(|n| !trip.notes.contains(n))
            .collect();
        let extra: Vec<_> = trip
            .notes
            .iter()
            .filter(|n| !expected.contains(n))
            .collect();
        if !missing.is_empty() {
            problems.push(format!("notes perdues : {missing:?}"));
        }
        if !extra.is_empty() {
            problems.push(format!("notes en trop : {extra:?}"));
        }
        if missing.is_empty() && extra.is_empty() {
            problems.push("notes relues dans un ordre différent".to_owned());
        }
    }
    problems
}

/// Contrôle minimal de l'en-tête produit : signature GPIF n'est pas pour GP5,
/// on vérifie donc la chaîne de version en tête de fichier.
pub fn check_header(bytes: &[u8]) -> Result<String> {
    if bytes.len() < 31 {
        bail!("fichier trop court ({} octets)", bytes.len());
    }
    let length = bytes[0] as usize;
    if length == 0 || length > 30 || 1 + length > bytes.len() {
        bail!("taille de version invalide : {length}");
    }
    let version = String::from_utf8_lossy(&bytes[1..1 + length]).to_string();
    if !version.starts_with("FICHIER GUITAR PRO v5") {
        bail!("version inattendue : {version:?}");
    }
    Ok(version)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn tuning_roundtrips_through_string_numbers() {
        let tuning = vec![40, 45, 50, 55, 59, 64];
        let strings = strings_from_tuning(&tuning);
        assert_eq!(strings[0], (1, 64));
        assert_eq!(strings[5], (6, 40));
        assert_eq!(tuning_from_strings(&strings), tuning);
    }

    #[test]
    fn sixteenth_ticks() {
        assert_eq!(
            beat_ticks(&Beat {
                duration: sixteenth(),
                ..Beat::default()
            }),
            240
        );
        let dotted = Duration {
            value: 16,
            dotted: true,
            ..Duration::default()
        };
        assert_eq!(
            beat_ticks(&Beat {
                duration: dotted,
                ..Beat::default()
            }),
            360
        );
    }
}

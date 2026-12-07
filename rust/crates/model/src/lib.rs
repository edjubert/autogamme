//! Types partagés du moteur auto_sheet : grille rythmique, notes de tablature,
//! accordages, manifeste et document éditable (`tablature.json`).
//!
//! Ce crate est le contrat entre les autres crates du workspace. Ne pas changer
//! les signatures publiques sans mettre à jour les agents qui les consomment.

use std::collections::BTreeMap;
use std::path::Path;

use anyhow::{bail, Context, Result};
use serde::{Deserialize, Serialize};

/// Nombre de cases (doubles croches) par temps.
pub const CELLS_PER_BEAT: i64 = 4;

/// Accordage, de la corde la plus grave à la plus aiguë (hauteurs MIDI).
pub type Tuning = [i32; 6];

/// Accordage classique EADGBE.
pub const STANDARD_TUNING: Tuning = [40, 45, 50, 55, 59, 64];

/// Nombre maximal de frettes prises en compte.
pub const MAX_FRET: i32 = 24;

/// Note MIDI brute, en secondes.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct MidiNote {
    pub start: f64,
    pub end: f64,
    pub pitch: i32,
}

/// Note de tablature : hauteur, corde, frette et case.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct TabNote {
    pub start: f64,
    pub end: f64,
    pub pitch: i32,
    pub string: usize,
    pub fret: i32,
    pub cell: i64,
    pub harmonic: bool,
}

/// Grille rythmique : conversion temps <-> case, alignée sur les beats.
#[derive(Debug, Clone, PartialEq)]
pub struct Grid {
    pub beats: Option<Vec<f64>>,
    pub cell_duration: f64,
}

impl Grid {
    pub fn uniform(cell_duration: f64) -> Self {
        Self { beats: None, cell_duration }
    }

    pub fn from_beats(beats: Vec<f64>) -> Self {
        Self { beats: Some(beats), cell_duration: 0.25 }
    }

    pub fn is_uniform(&self) -> bool {
        self.beats.is_none()
    }

    pub fn beat_interval(&self, index: usize) -> f64 {
        match &self.beats {
            None => self.cell_duration * CELLS_PER_BEAT as f64,
            Some(beats) => {
                if index + 1 < beats.len() {
                    beats[index + 1] - beats[index]
                } else if beats.len() >= 2 {
                    beats[beats.len() - 1] - beats[beats.len() - 2]
                } else {
                    self.cell_duration * CELLS_PER_BEAT as f64
                }
            }
        }
    }

    /// Case la plus proche d'un instant (peut être négative avant le premier beat).
    pub fn cell_for_time(&self, time: f64) -> i64 {
        let beats = match &self.beats {
            None => return (time / self.cell_duration).round() as i64,
            Some(beats) => beats,
        };
        if beats.is_empty() {
            return (time / self.cell_duration).round() as i64;
        }
        if time <= beats[0] {
            let interval = self.beat_interval(0);
            let value = if interval > 0.0 { (time - beats[0]) / interval } else { 0.0 };
            return (value * CELLS_PER_BEAT as f64).round() as i64;
        }
        let index = match beats.binary_search_by(|value| value.partial_cmp(&time).unwrap()) {
            Ok(found) => found,
            Err(insert) => insert - 1,
        };
        if index + 1 >= beats.len() {
            let interval = self.beat_interval(beats.len() - 1);
            let position = (beats.len() - 1) as f64 + (time - beats[beats.len() - 1]) / interval;
            return (position * CELLS_PER_BEAT as f64).round() as i64;
        }
        let interval = beats[index + 1] - beats[index];
        let fraction = if interval > 0.0 { (time - beats[index]) / interval } else { 0.0 };
        ((index as f64 + fraction) * CELLS_PER_BEAT as f64).round() as i64
    }

    /// Instant du début d'une case.
    pub fn time_for_cell(&self, cell: i64) -> f64 {
        let beats = match &self.beats {
            None => return cell as f64 * self.cell_duration,
            Some(beats) => beats,
        };
        if beats.is_empty() {
            return cell as f64 * self.cell_duration;
        }
        let beat = cell.div_euclid(CELLS_PER_BEAT);
        let remainder = cell.rem_euclid(CELLS_PER_BEAT) as f64;
        let fraction = remainder / CELLS_PER_BEAT as f64;
        if beat as usize >= beats.len() - 1 {
            let interval = self.beat_interval(beats.len() - 1);
            let offset = beat - (beats.len() as i64 - 1);
            return beats[beats.len() - 1] + (offset as f64 + fraction) * interval;
        }
        if beat < 0 {
            let interval = self.beat_interval(0);
            return beats[0] + (beat as f64 + fraction) * interval;
        }
        let interval = beats[beat as usize + 1] - beats[beat as usize];
        beats[beat as usize] + fraction * interval
    }

    /// Bornes temporelles d'une case.
    pub fn cell_span(&self, cell: i64) -> (f64, f64) {
        let start = self.time_for_cell(cell);
        let end = self.time_for_cell(cell + 1);
        (start, end.max(start + 0.03))
    }

    /// Tempo médian (BPM) ou tempo local autour d'une case.
    pub fn tempo_bpm(&self, cell: Option<i64>) -> f64 {
        match &self.beats {
            None => 60.0 / (self.cell_duration * CELLS_PER_BEAT as f64),
            Some(beats) => {
                if beats.len() < 2 {
                    return 60.0 / (self.cell_duration * CELLS_PER_BEAT as f64);
                }
                if let Some(cell) = cell {
                    let index = (cell.div_euclid(CELLS_PER_BEAT)).max(0) as usize;
                    let index = index.min(beats.len() - 1);
                    return 60.0 / self.beat_interval(index);
                }
                let mut durations: Vec<f64> = beats.windows(2).map(|w| w[1] - w[0]).filter(|d| *d > 0.0).collect();
                durations.sort_by(|a, b| a.partial_cmp(b).unwrap());
                let median = durations[durations.len() / 2];
                60.0 / median
            }
        }
    }
}

/// Lit un fichier MIDI et retourne ses notes (hors percussions), en secondes.
pub fn read_midi(path: &Path) -> Result<Vec<MidiNote>> {
    let data = std::fs::read(path).with_context(|| format!("lecture de {}", path.display()))?;
    let smf = midly::Smf::parse(&data).context("MIDI illisible")?;
    let ticks_per_beat = match smf.header.timing {
        midly::Timing::Metrical(ticks) => ticks.as_int() as f64,
        midly::Timing::Timecode(fps, sub) => (fps.as_f32() * sub as f32) as f64,
    };
    let mut notes = Vec::new();
    let mut tempo_us = 500_000.0_f64;
    for track in &smf.tracks {
        let mut absolute = 0.0_f64;
        let mut active: BTreeMap<(u8, u8), f64> = BTreeMap::new();
        for event in track {
            absolute += event.delta.as_int() as f64;
            let seconds = absolute / ticks_per_beat * (tempo_us / 1_000_000.0);
            match event.kind {
                midly::TrackEventKind::Meta(midly::MetaMessage::Tempo(tempo)) => {
                    tempo_us = tempo.as_int() as f64;
                }
                midly::TrackEventKind::Midi { channel, message } => match message {
                    // Un NoteOn de vélocité 0 vaut un NoteOff (encodage courant,
                    // notamment celui de pretty_midi).
                    midly::MidiMessage::NoteOn { key, vel } if vel.as_int() > 0 => {
                        active.insert((channel.as_int(), key.as_int()), seconds);
                    }
                    midly::MidiMessage::NoteOn { key, .. }
                    | midly::MidiMessage::NoteOff { key, .. } => {
                        if let Some(start) = active.remove(&(channel.as_int(), key.as_int())) {
                            notes.push(MidiNote { start, end: seconds, pitch: key.as_int() as i32 });
                        }
                    }
                    _ => {}
                },
                _ => {}
            }
        }
    }
    notes.sort_by(|a, b| a.start.partial_cmp(&b.start).unwrap().then(a.pitch.cmp(&b.pitch)));
    Ok(notes)
}

/// Manifeste écrit dans chaque génération (contrat avec l'app macOS).
#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Manifest {
    pub source: String,
    pub title: String,
    pub created_at: String,
    pub files: ManifestFiles,
    pub cell_ms: f64,
    pub note_count: usize,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub bpm: Option<f64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub tuning: Option<Vec<i32>>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub beats: Option<Vec<f64>>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub beats_per_bar: Option<u8>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub harmonic_count: Option<usize>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ManifestFiles {
    pub audio: Option<String>,
    pub midi: String,
    pub playback: Option<String>,
    pub musicxml: String,
    pub tab: String,
    pub svg: Option<String>,
    #[serde(rename = "tabPdf")]
    pub tab_pdf: Option<String>,
    #[serde(rename = "tabJson")]
    pub tab_json: Option<String>,
    #[serde(rename = "tabMusicxml")]
    pub tab_musicxml: Option<String>,
    #[serde(rename = "tabSvg")]
    pub tab_svg: Option<String>,
}

/// Document éditable `tablature.json`.
#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct TabDocument {
    pub tuning: Vec<i32>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub beats_per_bar: Option<u8>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub cell_ms: Option<f64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub beats: Option<Vec<f64>>,
    pub notes: Vec<TabDocumentNote>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct TabDocumentNote {
    pub cell: i64,
    pub string: usize,
    pub fret: i32,
    #[serde(default)]
    pub harmonic: bool,
}

impl TabDocument {
    /// Reconstruit notes, grille et accordage depuis un document.
    pub fn into_notes(self) -> Result<(Vec<TabNote>, Grid, Tuning)> {
        if self.tuning.len() != 6 {
            bail!("tablature.json : accordage à 6 cordes attendu");
        }
        let mut tuning = STANDARD_TUNING;
        for (index, value) in self.tuning.iter().enumerate() {
            tuning[index] = *value;
        }
        let grid = Grid {
            beats: self.beats,
            cell_duration: self.cell_ms.map(|ms| ms / 1000.0).unwrap_or(0.25),
        };
        let mut notes = Vec::with_capacity(self.notes.len());
        for entry in self.notes {
            let (start, end) = grid.cell_span(entry.cell);
            notes.push(TabNote {
                start,
                end,
                pitch: tuning[entry.string] + entry.fret,
                string: entry.string,
                fret: entry.fret,
                cell: entry.cell,
                harmonic: entry.harmonic,
            });
        }
        notes.sort_by(|a, b| a.cell.cmp(&b.cell).then(b.pitch.cmp(&a.pitch)));
        Ok((notes, grid, tuning))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn uniform_roundtrip() {
        let grid = Grid::uniform(0.125);
        assert_eq!(grid.cell_for_time(0.3), 2);
        assert_eq!(grid.time_for_cell(2), 0.25);
    }

    #[test]
    fn reads_notes_closed_by_zero_velocity() {
        let path = std::path::Path::new(env!("CARGO_MANIFEST_DIR"))
            .join("../../fixtures/tiny.mid");
        let notes = read_midi(&path).expect("tiny.mid lisible");
        assert_eq!(notes.len(), 6);
        assert_eq!(notes[0].pitch, 40);
        assert!(notes[0].start.abs() < 1e-6);
    }

    #[test]
    fn beat_map_roundtrip() {
        let grid = Grid::from_beats(vec![0.0, 0.5, 1.1, 1.5]);
        assert_eq!(grid.cell_for_time(0.0), 0);
        assert_eq!(grid.cell_for_time(0.25), 2);
        assert_eq!(grid.cell_for_time(1.1), 8);
        assert!((grid.time_for_cell(6) - 0.8).abs() < 1e-9);
    }
}

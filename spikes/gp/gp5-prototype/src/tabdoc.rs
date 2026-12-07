//! Lecture du document éditable `tablature.json` (contrat `auto_sheet_model::TabDocument`).
//!
//! Le prototype ne dépend pas du workspace Rust : la structure est recopiée ici
//! pour garder le spike autonome (cargo build depuis spikes/gp/gp5-prototype).

use std::collections::BTreeMap;

use anyhow::{Context, Result, bail};
use serde::Deserialize;

/// Cases (doubles croches) par temps, comme `auto_sheet_model::CELLS_PER_BEAT`.
pub const CELLS_PER_BEAT: i64 = 4;

/// Durée d'une noire en ticks Guitar Pro (`DURATION_QUARTER_TIME`).
pub const QUARTER_TICKS: i64 = 960;

/// Durée d'une case (double croche) en ticks.
pub const CELL_TICKS: i64 = QUARTER_TICKS / CELLS_PER_BEAT;

#[derive(Debug, Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct TabDocument {
    pub tuning: Vec<i32>,
    #[serde(default)]
    pub beats_per_bar: Option<u8>,
    #[serde(default)]
    pub cell_ms: Option<f64>,
    #[serde(default)]
    pub beats: Option<Vec<f64>>,
    pub notes: Vec<TabDocumentNote>,
}

#[derive(Debug, Clone, Deserialize)]
pub struct TabDocumentNote {
    pub cell: i64,
    /// Index de corde, 0 = corde la plus grave.
    pub string: usize,
    pub fret: i32,
    #[serde(default)]
    pub harmonic: bool,
}

impl TabDocument {
    pub fn load(path: &str) -> Result<Self> {
        let raw = std::fs::read_to_string(path).with_context(|| format!("lecture de {path}"))?;
        let doc: TabDocument =
            serde_json::from_str(&raw).with_context(|| format!("JSON invalide dans {path}"))?;
        if doc.tuning.len() != 6 {
            bail!("accordage à 6 cordes attendu, {} trouvés", doc.tuning.len());
        }
        for note in &doc.notes {
            if note.string >= 6 {
                bail!("note hors instrument : corde {}", note.string);
            }
            if !(0..=24).contains(&note.fret) {
                bail!("frette hors bornes : {}", note.fret);
            }
        }
        Ok(doc)
    }

    pub fn beats_per_bar(&self) -> u8 {
        self.beats_per_bar.unwrap_or(4)
    }

    pub fn cells_per_bar(&self) -> i64 {
        i64::from(self.beats_per_bar()) * CELLS_PER_BEAT
    }

    /// Tempo déduit de la durée d'une case, 120 BPM par défaut.
    pub fn bpm(&self) -> f64 {
        match self.cell_ms {
            Some(ms) if ms > 0.0 => 60_000.0 / (ms * CELLS_PER_BEAT as f64),
            _ => 120.0,
        }
    }

    pub fn cell_count(&self) -> i64 {
        self.notes
            .iter()
            .map(|note| note.cell + 1)
            .max()
            .unwrap_or(0)
    }

    pub fn bar_count(&self) -> i64 {
        let cells = self.cells_per_bar();
        ((self.cell_count() + cells - 1) / cells).max(1)
    }

    /// Notes groupées par case absolue, dans l'ordre du document.
    pub fn notes_by_cell(&self) -> BTreeMap<i64, Vec<&TabDocumentNote>> {
        let mut map: BTreeMap<i64, Vec<&TabDocumentNote>> = BTreeMap::new();
        for note in &self.notes {
            map.entry(note.cell).or_default().push(note);
        }
        map
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn doc(notes: Vec<TabDocumentNote>) -> TabDocument {
        TabDocument {
            tuning: vec![40, 45, 50, 55, 59, 64],
            beats_per_bar: Some(4),
            cell_ms: Some(125.0),
            beats: None,
            notes,
        }
    }

    #[test]
    fn tempo_from_cell_ms() {
        assert_eq!(doc(Vec::new()).bpm(), 120.0);
        let mut d = doc(Vec::new());
        d.cell_ms = Some(250.0);
        assert_eq!(d.bpm(), 60.0);
    }

    #[test]
    fn bar_count_rounds_up() {
        let note = |cell| TabDocumentNote {
            cell,
            string: 0,
            fret: 0,
            harmonic: false,
        };
        assert_eq!(doc(vec![note(0)]).bar_count(), 1);
        assert_eq!(doc(vec![note(15)]).bar_count(), 1);
        assert_eq!(doc(vec![note(16)]).bar_count(), 2);
        assert_eq!(doc(Vec::new()).bar_count(), 1);
    }
}

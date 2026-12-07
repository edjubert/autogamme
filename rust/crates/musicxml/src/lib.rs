//! Génération du MusicXML de partition (remplace music21).
//!
//! Contrat (voir src/auto_sheet/score.py) : une partie "Guitar", nom
//! d'instrument "Guitare (scordatura D A D A D F)" si l'accordage n'est pas le
//! classique, clé de sol 8vb (clef-octave-change -1), tempo (per-minute),
//! signature de mesure beats_per_bar/4, titre dans movement-title, notes
//! quantifiées sur la grille (une note par (case, corde), durées = case).

use std::path::Path;

use anyhow::Result;
use auto_sheet_model::{Grid, TabNote, Tuning};

/// Écrit un MusicXML lisible par MuseScore/Verovio.
pub fn write_musicxml(
    notes: &[TabNote],
    grid: &Grid,
    tuning: &Tuning,
    title: &str,
    bpm: f64,
    beats_per_bar: u8,
    out: &Path,
) -> Result<()> {
    let _ = (notes, grid, tuning, title, bpm, beats_per_bar, out);
    todo!("génération MusicXML depuis les notes de tablature")
}

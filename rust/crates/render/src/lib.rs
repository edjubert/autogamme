//! Rendu du MIDI de lecture et du PDF de tablature.
//!
//! - write_playback_midi : note = hauteur de corde à vide + frette, début à
//!   grid.time_for_cell(cell), fin = max(fin d'origine, 60 % de la case),
//!   programme 24 (guitare nylon), vélocité 80, tempo initial = tempo médian.
//! - tab_to_pdf : A4 portrait, marges 40 pt, libellé de corde à gauche (16 pt),
//!   2 mesures par système selon beats_per_bar (4 cases par temps), barres de
//!   mesure épaisses et temps fins, repère "tempo N" au-dessus de chaque système
//!   (gras si écart > 12 % avec le système précédent), systèmes sans note
//!   sautés, titre + numéro de page.

use std::path::Path;

use anyhow::Result;
use auto_sheet_model::{Grid, TabNote, Tuning};

/// Écrit le MIDI de lecture correspondant aux notes de tablature.
pub fn write_playback_midi(
    notes: &[TabNote],
    grid: &Grid,
    tuning: &Tuning,
    out: &Path,
) -> Result<()> {
    let _ = (notes, grid, tuning, out);
    todo!("port de playback_from_notes (src/auto_sheet/playback.py)")
}

/// Écrit le PDF de tablature.
pub fn tab_to_pdf(
    notes: &[TabNote],
    grid: &Grid,
    tuning: &Tuning,
    beats_per_bar: u8,
    title: &str,
    out: &Path,
) -> Result<()> {
    let _ = (notes, grid, tuning, beats_per_bar, title, out);
    todo!("port de tab_to_pdf (src/auto_sheet/tab_pdf.py)")
}

//! Attribution corde/frette, extraction des notes de tablature et rendu ASCII.
//!
//! Contrat attendu (miroir de src/auto_sheet/tab.py) :
//! - assign_string_fret : frette la plus basse possible, cordes déjà utilisées
//!   exclues (une corde par note simultanée), None si hors tessiture.
//! - extract_notes : regroupe les notes MIDI par case via la grille, ne garde
//!   qu'une hauteur par (case, hauteur), attribue les cordes des aigus vers les
//!   graves, ramène les cases négatives à 0, trie par (case, hauteur décroissante).
//! - render_ascii : 48 cases par ligne, une ligne par corde (aiguë en haut),
//!   en-tête "# accordage D A D A D F, mesure 4/4 estimée, tempo médian ~123 BPM,
//!   une case = double croche", ◇ devant les harmoniques, largeur de case 4 si
//!   au moins une harmonique, 3 sinon.

use auto_sheet_model::{Grid, MidiNote, TabNote, Tuning};

/// Choisit (corde, frette) pour une hauteur MIDI, hors cordes déjà utilisées.
pub fn assign_string_fret(
    pitch: i32,
    tuning: &Tuning,
    used_strings: &[usize],
) -> Option<(usize, i32)> {
    let _ = (pitch, tuning, used_strings);
    todo!("port de assign_string_fret (voir src/auto_sheet/tab.py)")
}

/// Construit les notes de tablature à partir des notes MIDI et de la grille.
pub fn extract_notes(midi: &[MidiNote], tuning: &Tuning, grid: &Grid) -> Vec<TabNote> {
    let _ = (midi, tuning, grid);
    todo!("port de extract_notes")
}

/// Rend la tablature ASCII (contrat : voir src/auto_sheet/tab.py render_tab).
pub fn render_ascii(
    notes: &[TabNote],
    tuning: &Tuning,
    beats_per_bar: Option<u8>,
    tempo_bpm: f64,
) -> String {
    let _ = (notes, tuning, beats_per_bar, tempo_bpm);
    todo!("port de render_tab")
}

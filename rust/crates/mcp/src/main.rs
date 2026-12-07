//! Serveur MCP (JSON-RPC sur stdio) pour piloter auto_sheet depuis une IA.
//!
//! Outils attendus :
//! - chapters_list(url) : chapitres d'une vidéo.
//! - generate(source, out, tuning?, chapter?, fingering?) : lance le CLI et
//!   renvoie un résumé (titre, notes, bpm, chemins).
//! - rerender(dir, tuning?, fingering?, observations?) : recalcule une génération.
//! - render_tab(dir) : régénère tablature/PDF/MIDI depuis tablature.json.
//! - tablature_read(dir, cell_start?, cell_end?, string?, fret?) : notes du document.
//! - tablature_set_note(dir, cell, string, fret, harmonic?) : ajoute/modifie.
//! - tablature_remove_note(dir, cell, string) : supprime.
//! - tablature_move_note(dir, from_cell, from_string, to_cell, to_string).
//! - tablature_stats(dir) : médiane de frette, notes > 12, sauts, densité.
//! - review(dir) : passages suspects (densité/tempo, écarts de main, hors tessiture).
//! - export(dir, format) : chemins des exports disponibles (musicxml, pdf, svg).
//!
//! Accès fichiers limité à AUTO_SHEET_WORKSPACE (ou dossier courant), chemins
//! validés, aucune commande shell arbitraire. Tests JSON-RPC en stdio.

fn main() -> anyhow::Result<()> {
    anyhow::bail!("serveur MCP non implémenté")
}

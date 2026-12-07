//! Optimisation du doigté (choix corde/frette et positions de main).
//!
//! Remplace l'attribution gloutonne « frette la plus basse » par une
//! optimisation sous contraintes : coût de déplacement de main, écart maximal
//! de la main, cordes à vide, cordes croisées, positions hautes, transitions.
//!
//! Contrat attendu :
//! - optimize(notes, tuning, options) -> Vec<TabNote> : mêmes notes (pitch,
//!   cell, start, end, harmonic) avec string/fret réattribués.
//! - Programmation dynamique (Viterbi) sur les positions de main : pour chaque
//!   attaque (cell), on choisit une position (frette de référence 0..=19) et une
//!   affectation corde/frette par note, sous contrainte d'écart <= max_span.
//! - Coût à documenter et tester : déplacement de position, écart à la
//!   position, frette haute, corde croisée, corde à vide (bonus), note
//!   impossible (repli sur l'attribution existante).

use auto_sheet_model::{TabNote, Tuning};

#[derive(Debug, Clone, Copy)]
pub struct FingeringOptions {
    /// Écart maximal entre la position de main et la frette jouée.
    pub max_span: i32,
    /// Frette maximale acceptée.
    pub max_fret: i32,
    /// Coût d'un déplacement de main d'une case.
    pub position_shift_cost: f64,
    /// Bonus pour une corde à vide.
    pub open_string_bonus: f64,
}

impl Default for FingeringOptions {
    fn default() -> Self {
        Self {
            max_span: 5,
            max_fret: 19,
            position_shift_cost: 1.0,
            open_string_bonus: 0.5,
        }
    }
}

/// Réattribue cordes et frettes pour rendre le doigté jouable et stable.
pub fn optimize(notes: &[TabNote], tuning: &Tuning, options: &FingeringOptions) -> Vec<TabNote> {
    let _ = (notes, tuning, options);
    todo!("optimisation Viterbi du doigté (voir doc de crate)")
}

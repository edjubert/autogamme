//! Optimisation du doigté (choix corde/frette et positions de main).
//!
//! Remplace l'attribution gloutonne « frette la plus basse » par une
//! optimisation sous contraintes : coût de déplacement de main, écart maximal
//! de la main, cordes à vide, cordes croisées, positions hautes, transitions.
//!
//! # Contrat
//!
//! `optimize(notes, tuning, options)` retourne les mêmes notes (pitch, cell,
//! start, end, harmonic) avec `string` et `fret` réattribués. Aucune note n'est
//! perdue : une note impossible à placer garde son attribution d'entrée.
//!
//! # Modèle de coût
//!
//! Le coût est une somme de termes, à minimiser par programmation dynamique.
//! L'ordre de grandeur voulu est : frette haute < écart à la position <
//! déplacement de main. Une note peut donc monter d'une case pour épargner un
//! déplacement, mais pas pour épargner un dixième de case. Au-delà de la
//! douzième case la hauteur devient prohibitrice : franchir la jonction du corps
//! ne doit jamais se décider pour gagner du déplacement.
//!
//! - `position_shift_cost` (1,0) par case de déplacement de la main entre deux
//!   attaques. Les cases sans attaque ne coûtent rien : la main se déplace
//!   pendant les silences.
//! - `gap_cost` (0,6) par case d'écart entre la position de main `p` et la
//!   frette `f` effectivement jouée, l'écart valant `f - p` : la pénalité
//!   croît à mesure que la note s'éloigne du bas de la main.
//! - `high_fret_cost` (0,3) par frette au-dessus de la corde à vide. Départage
//!   deux cordes pour une même hauteur et freine la dérive vers les positions
//!   hautes, sans peser plus qu'un déplacement.
//! - `high_fret_barrier_cost` (24) par case au carré au-delà de
//!   `high_fret_barrier` (12) : une note à la treizième case coûte 24, une note
//!   à la quinzième 144, soit plus qu'un aller-retour de main de bout en bout du
//!   manche. Le mur reste franchissable quand la hauteur n'a pas d'autre
//!   lecture, jamais pour épargner un déplacement.
//! - `cross_string_cost` (0,8) par corde croisée : une note plus grave placée
//!   sur une corde plus aiguë qu'une note plus aiguë de la même attaque.
//! - `-open_string_bonus` par corde à vide.
//! - `IMPOSSIBLE_COST` (100) quand une note n'a aucune corde disponible : elle
//!   est alors conservée telle quelle (repli sur l'attribution d'entrée).
//!
//! Contraintes dures : `0 <= frette <= max_fret`, et pour une note frettée
//! `position <= frette <= position + max_span`. Une main en position `p` couvre
//! les frettes `p` à `p + max_span`, pas la symétrie `p - max_span`. Les cordes
//! à vide échappent à la contrainte d'écart, la main n'ayant pas à les atteindre.
//!
//! # Algorithme
//!
//! Les notes sont regroupées par attaque (`cell`), chaque attaque ne pouvant
//! porter qu'une note par corde. Pour chaque attaque et chaque position
//! candidate `0..=max_fret`, une recherche exhaustive avec élagage choisit
//! l'affectation corde/frette de coût minimal (au plus six notes, donc un
//! millier de branches). Un Viterbi sur les positions, avec
//! `position_shift_cost * |p - q|` en transition, minimise ensuite le coût
//! cumulé sur toute la pièce.
//!
//! Les harmoniques gardent leur corde et leur frette : leur position est une
//! propriété du geste, pas un choix. Elles ne contraignent pas la position
//! (leur écart est facturé en valeur absolue), pour ne pas invalider une attaque
//! entière.

use std::collections::BTreeMap;

use auto_sheet_model::{TabNote, Tuning};

#[derive(Debug, Clone, Copy)]
pub struct FingeringOptions {
    /// Écart maximal entre le bas de la main et la frette jouée.
    pub max_span: i32,
    /// Frette maximale acceptée.
    pub max_fret: i32,
    /// Coût d'un déplacement de main d'une case.
    pub position_shift_cost: f64,
    /// Bonus pour une corde à vide.
    pub open_string_bonus: f64,
    /// Coût par case d'écart entre le bas de la main et la frette jouée.
    pub gap_cost: f64,
    /// Coût par frette au-dessus de la corde à vide.
    pub high_fret_cost: f64,
    /// Coût d'une note grave posée sur une corde plus aiguë qu'une note aiguë.
    pub cross_string_cost: f64,
    /// Frette au-delà de laquelle la hauteur coûte quadratiquement plus cher.
    pub high_fret_barrier: i32,
    /// Coefficient quadratique de la pénalité au-delà de la barrière.
    pub high_fret_barrier_cost: f64,
}

impl Default for FingeringOptions {
    fn default() -> Self {
        Self {
            max_span: 5,
            max_fret: 19,
            position_shift_cost: 1.0,
            open_string_bonus: 0.5,
            gap_cost: 0.6,
            high_fret_cost: 0.3,
            cross_string_cost: 0.8,
            high_fret_barrier: 12,
            high_fret_barrier_cost: 24.0,
        }
    }
}

/// Coût d'une note laissée à son attribution d'entrée, faute de corde.
///
/// Volontairement modéré : quand la transcription lit une attaque trop large
/// pour une main (un La5 isolé au-dessus d'un accord en case 7), conserver la
/// note coûte moins que de déplacer tout l'accord au-delà de la barrière.
const IMPOSSIBLE_COST: f64 = 100.0;

/// Note d'une attaque, avec son attribution d'entrée.
#[derive(Debug, Clone, Copy)]
struct AttackNote {
    /// Indice dans la tranche d'entrée.
    index: usize,
    pitch: i32,
    string: usize,
    fret: i32,
    harmonic: bool,
}

/// Plan d'une attaque : coût et affectation pour chaque position candidate.
struct AttackPlan {
    notes: Vec<AttackNote>,
    costs: Vec<f64>,
    assignments: Vec<Vec<(usize, i32)>>,
}

/// Réattribue cordes et frettes pour rendre le doigté jouable et stable.
pub fn optimize(notes: &[TabNote], tuning: &Tuning, options: &FingeringOptions) -> Vec<TabNote> {
    if notes.is_empty() {
        return Vec::new();
    }
    let max_fret = options.max_fret.max(0);
    let position_count = max_fret as usize + 1;

    // Regroupement par attaque, dans l'ordre des cases.
    let mut by_cell: BTreeMap<i64, Vec<AttackNote>> = BTreeMap::new();
    for (index, note) in notes.iter().enumerate() {
        by_cell.entry(note.cell).or_default().push(AttackNote {
            index,
            pitch: note.pitch,
            string: note.string,
            fret: note.fret,
            harmonic: note.harmonic,
        });
    }

    let strings = tuning.len();
    let plans: Vec<AttackPlan> = by_cell
        .into_values()
        .map(|mut cell| {
            // Hauteurs décroissantes : les aigus choisissent leur corde d'abord.
            cell.sort_by(|a, b| b.pitch.cmp(&a.pitch).then(a.index.cmp(&b.index)));
            plan_attack(&cell, tuning, options, position_count, strings)
        })
        .collect();

    // Viterbi : acc[position] = coût cumulé minimal pour finir à cette position.
    let mut acc = vec![0.0_f64; position_count];
    let mut back: Vec<Vec<u16>> = Vec::with_capacity(plans.len());
    for plan in &plans {
        let mut next = vec![f64::INFINITY; position_count];
        let mut from = vec![0_u16; position_count];
        for target in 0..position_count {
            let own = plan.costs[target];
            if !own.is_finite() {
                continue;
            }
            for (source, previous) in acc.iter().enumerate() {
                if !previous.is_finite() {
                    continue;
                }
                let shift =
                    options.position_shift_cost * (target as i32 - source as i32).abs() as f64;
                let total = previous + shift + own;
                if total < next[target] {
                    next[target] = total;
                    from[target] = source as u16;
                }
            }
        }
        back.push(from);
        acc = next;
    }

    // Remontée : meilleure position finale (la plus basse à coût égal), puis
    // choix attaque par attaque.
    let mut end = 0;
    for candidate in 1..position_count {
        if acc[candidate] < acc[end] {
            end = candidate;
        }
    }
    let mut chosen = vec![end; plans.len()];
    let mut position = end;
    for index in (0..plans.len()).rev() {
        if index > 0 {
            position = back[index][position] as usize;
            chosen[index - 1] = position;
        }
    }

    let mut out = notes.to_vec();
    for (plan, position) in plans.iter().zip(chosen.iter()) {
        for (note, (string, fret)) in plan.notes.iter().zip(plan.assignments[*position].iter()) {
            out[note.index].string = *string;
            out[note.index].fret = *fret;
        }
    }
    out
}

/// Coût et affectation de chaque position pour une attaque.
fn plan_attack(
    notes: &[AttackNote],
    tuning: &Tuning,
    options: &FingeringOptions,
    position_count: usize,
    strings: usize,
) -> AttackPlan {
    let mut costs = Vec::with_capacity(position_count);
    let mut assignments = Vec::with_capacity(position_count);
    for position in 0..position_count {
        let candidates: Vec<Vec<Candidate>> = notes
            .iter()
            .map(|note| candidates(note, tuning, position as i32, options))
            .collect();
        let mut searcher = Searcher {
            notes,
            candidates: &candidates,
            strings,
            cross_string_cost: options.cross_string_cost,
            best: None,
        };
        let mut placed = Vec::with_capacity(notes.len());
        searcher.search(0, 0, &mut placed, 0.0);
        match searcher.best {
            Some((cost, assignment)) => {
                costs.push(cost);
                assignments.push(assignment);
            }
            // Aucune affectation, même en conservant les notes telles quelles :
            // on retombe sur l'attribution d'entrée, sans préférence de position.
            None => {
                costs.push(IMPOSSIBLE_COST * notes.len() as f64);
                assignments.push(notes.iter().map(|note| (note.string, note.fret)).collect());
            }
        }
    }
    AttackPlan {
        notes: notes.to_vec(),
        costs,
        assignments,
    }
}

/// Une corde possible pour une note, avec son coût.
type Candidate = (usize, i32, f64);

/// Cordes possibles pour une note à une position de main donnée.
///
/// Une harmonique garde sa corde et sa frette. Une note frettée est candidate
/// sur chaque corde où sa frette tombe dans `0..=max_fret` et à portée de main.
fn candidates(
    note: &AttackNote,
    tuning: &Tuning,
    position: i32,
    options: &FingeringOptions,
) -> Vec<Candidate> {
    if note.harmonic {
        // Frette figée : l'écart à la main est facturé, jamais interdit.
        let gap = options.gap_cost * (note.fret - position).abs() as f64;
        return vec![(
            note.string,
            note.fret,
            height_cost(note.fret, options) + gap,
        )];
    }
    let mut list = Vec::with_capacity(tuning.len());
    for (string, open) in tuning.iter().enumerate() {
        let fret = note.pitch - open;
        if let Some(cost) = fretted_cost(fret, position, options) {
            list.push((string, fret, cost));
        }
    }
    list
}

/// Coût d'une frette, hors contrainte de main.
///
/// La hauteur coûte linéairement, puis quadratiquement au-delà de la barrière :
/// passer la douzième case par substitution de corde ne doit pas être gratuit,
/// alors qu'une note déjà haute n'a pas d'alternative.
fn height_cost(fret: i32, options: &FingeringOptions) -> f64 {
    let beyond = (fret - options.high_fret_barrier).max(0) as f64;
    options.high_fret_cost * fret as f64 + options.high_fret_barrier_cost * beyond * beyond
}

/// Coût d'une note frettée à une frette donnée, `None` si injouable.
///
/// La main en position `position` couvre `position..=position + max_span` : une
/// frette sous la position est hors d'atteinte, une frette au-dessus du pouce
/// aussi.
fn fretted_cost(fret: i32, position: i32, options: &FingeringOptions) -> Option<f64> {
    if !(0..=options.max_fret).contains(&fret) {
        return None;
    }
    if fret == 0 {
        return Some(height_cost(fret, options) - options.open_string_bonus);
    }
    if fret < position || fret > position + options.max_span {
        return None;
    }
    Some(height_cost(fret, options) + options.gap_cost * (fret - position) as f64)
}

/// Recherche exhaustive élaguée de l'affectation corde/frette d'une attaque.
///
/// `placed` contient les couples (corde, frette) déjà fixés, dans l'ordre des
/// hauteurs décroissantes, ce qui permet de facturer les cordes croisées.
struct Searcher<'a> {
    notes: &'a [AttackNote],
    candidates: &'a [Vec<Candidate>],
    strings: usize,
    cross_string_cost: f64,
    best: Option<(f64, Vec<(usize, i32)>)>,
}

impl Searcher<'_> {
    fn search(&mut self, index: usize, mask: u32, placed: &mut Vec<(usize, i32)>, cost: f64) {
        if let Some((best_cost, _)) = self.best {
            if cost >= best_cost {
                return;
            }
        }
        if index == self.notes.len() {
            self.best = Some((cost, placed.clone()));
            return;
        }
        let note = &self.notes[index];
        for (string, fret, extra) in &self.candidates[index] {
            let bit = 1_u32 << string;
            if mask & bit != 0 {
                continue;
            }
            let cross = self.crossing_cost(placed, index, *string);
            placed.push((*string, *fret));
            self.search(index + 1, mask | bit, placed, cost + extra + cross);
            placed.pop();
        }
        // Repli : la note garde son attribution d'entrée. Seulement quand les
        // cordes manquent, pour ne pas payer ce coût sans nécessité. Sa corde
        // reste occupée si elle est libre, sinon deux notes partageraient un
        // doigté.
        let free = self.strings.saturating_sub(mask.count_ones() as usize);
        let remaining = self.notes.len() - index;
        let note_has_no_place = self.candidates[index]
            .iter()
            .all(|(string, _, _)| mask & (1_u32 << string) != 0);
        if note_has_no_place || remaining > free {
            let cross = self.crossing_cost(placed, index, note.string);
            placed.push((note.string, note.fret));
            self.search(
                index + 1,
                mask | (1_u32 << note.string),
                placed,
                cost + IMPOSSIBLE_COST + cross,
            );
            placed.pop();
        }
    }

    /// Coût des cordes croisées introduites par une corde donnée.
    ///
    /// Les notes déjà fixées sont plus aiguës (ordre décroissant) : poser la
    /// note courante sur une corde plus aiguë qu'une note plus aiguë croise les
    /// doigts.
    fn crossing_cost(&self, placed: &[(usize, i32)], index: usize, string: usize) -> f64 {
        let crossings = placed
            .iter()
            .enumerate()
            .filter(|(other, (other_string, _))| {
                self.notes[*other].pitch > self.notes[index].pitch && *other_string < string
            })
            .count();
        crossings as f64 * self.cross_string_cost
    }
}

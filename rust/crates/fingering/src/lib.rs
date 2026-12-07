//! Viterbi fingering and video observation support.


use std::collections::BTreeMap;

use autogamme_model::{Grid, TabNote, Tuning};

#[derive(Debug, Clone, Copy)]
pub struct FingeringOptions {
    pub max_span: i32,
    pub max_fret: i32,
    pub position_shift_cost: f64,
    pub open_string_bonus: f64,
    pub gap_cost: f64,
    pub high_fret_cost: f64,
    pub cross_string_cost: f64,
    pub high_fret_barrier: i32,
    pub high_fret_barrier_cost: f64,
    pub observation_weight: f64,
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
            observation_weight: 0.0,
        }
    }
}

const IMPOSSIBLE_COST: f64 = 100.0;

const MIN_OBSERVATION_SIGMA: f64 = 0.5;

#[derive(Debug, Clone, Copy, PartialEq)]
pub struct HandObservation {
    pub start: f64,
    pub end: f64,
    pub fret: f64,
    pub confidence: f64,
    pub dispersion: f64,
}

#[derive(Debug, Clone, PartialEq)]
pub struct Fingering {
    pub notes: Vec<TabNote>,
    pub positions: Vec<(i64, i32)>,
}

#[derive(Debug, Clone, Copy)]
struct AttackNote {
    index: usize,
    pitch: i32,
    string: usize,
    fret: i32,
    harmonic: bool,
}

struct AttackPlan {
    cell: i64,
    notes: Vec<AttackNote>,
    costs: Vec<f64>,
    assignments: Vec<Vec<(usize, i32)>>,
}

pub fn optimize(notes: &[TabNote], tuning: &Tuning, options: &FingeringOptions) -> Vec<TabNote> {
    solve(notes, tuning, options, None, &[]).notes
}

pub fn optimize_with_observations(
    notes: &[TabNote],
    tuning: &Tuning,
    options: &FingeringOptions,
    grid: &Grid,
    observations: &[HandObservation],
) -> Vec<TabNote> {
    solve(notes, tuning, options, Some(grid), observations).notes
}

pub fn solve(
    notes: &[TabNote],
    tuning: &Tuning,
    options: &FingeringOptions,
    grid: Option<&Grid>,
    observations: &[HandObservation],
) -> Fingering {
    if notes.is_empty() {
        return Fingering {
            notes: Vec::new(),
            positions: Vec::new(),
        };
    }
    let max_fret = options.max_fret.max(0);
    let position_count = max_fret as usize + 1;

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
    let mut plans: Vec<AttackPlan> = Vec::with_capacity(by_cell.len());
    for (cell, mut attack) in by_cell {
        attack.sort_by(|a, b| b.pitch.cmp(&a.pitch).then(a.index.cmp(&b.index)));
        let mut plan = plan_attack(cell, &attack, tuning, options, position_count, strings);
        if let Some(grid) = grid {
            add_observations(
                &mut plan.costs,
                grid.time_for_cell(cell),
                options,
                observations,
            );
        }
        plans.push(plan);
    }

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
    let mut positions = Vec::with_capacity(plans.len());
    for (plan, position) in plans.iter().zip(chosen.iter()) {
        for (note, (string, fret)) in plan.notes.iter().zip(plan.assignments[*position].iter()) {
            out[note.index].string = *string;
            out[note.index].fret = *fret;
        }
        positions.push((plan.cell, *position as i32));
    }
    Fingering {
        notes: out,
        positions,
    }
}

fn add_observations(
    costs: &mut [f64],
    time: f64,
    options: &FingeringOptions,
    observations: &[HandObservation],
) {
    if options.observation_weight <= 0.0 || observations.is_empty() {
        return;
    }
    for observation in observations {
        let finite = observation.start.is_finite()
            && observation.end.is_finite()
            && observation.fret.is_finite()
            && observation.confidence.is_finite()
            && observation.dispersion.is_finite();
        if !finite || time < observation.start || time > observation.end {
            continue;
        }
        let sigma = observation.dispersion.max(MIN_OBSERVATION_SIGMA);
        let weight = options.observation_weight * observation.confidence.clamp(0.0, 1.0)
            / (2.0 * sigma * sigma);
        for (position, cost) in costs.iter_mut().enumerate() {
            let delta = position as f64 - observation.fret;
            *cost += weight * delta * delta;
        }
    }
}

fn plan_attack(
    cell: i64,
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
            None => {
                costs.push(IMPOSSIBLE_COST * notes.len() as f64);
                assignments.push(notes.iter().map(|note| (note.string, note.fret)).collect());
            }
        }
    }
    AttackPlan {
        cell,
        notes: notes.to_vec(),
        costs,
        assignments,
    }
}

type Candidate = (usize, i32, f64);

fn candidates(
    note: &AttackNote,
    tuning: &Tuning,
    position: i32,
    options: &FingeringOptions,
) -> Vec<Candidate> {
    if note.harmonic {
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

fn height_cost(fret: i32, options: &FingeringOptions) -> f64 {
    let beyond = (fret - options.high_fret_barrier).max(0) as f64;
    options.high_fret_cost * fret as f64 + options.high_fret_barrier_cost * beyond * beyond
}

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

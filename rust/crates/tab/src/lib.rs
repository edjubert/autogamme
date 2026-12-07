//! Attribution corde/frette, extraction des notes de tablature et rendu ASCII.
//!
//! Port de src/auto_sheet/tab.py :
//! - assign_string_fret : frette la plus basse possible, cordes déjà utilisées
//!   exclues (une corde par note simultanée), None si hors tessiture.
//! - extract_notes : regroupe les notes MIDI par case via la grille, ne garde
//!   qu'une hauteur par (case, hauteur), attribue les cordes des aigus vers les
//!   graves, ramène les cases négatives à 0, trie par (case, hauteur décroissante).
//! - estimate_cell_duration : pulsation par autocorrélation des attaques.
//! - build_cells : regroupement des notes par case de la grille.
//! - render_ascii : 48 cases par ligne, une ligne par corde (aiguë en haut),
//!   en-tête "# accordage E A D G B e, mesure 4/4 estimée, tempo médian ~120 BPM,
//!   une case = double croche", ◇ devant les harmoniques, largeur de case 4 si
//!   au moins une harmonique, 3 sinon.

use std::collections::BTreeMap;

use auto_sheet_model::{Grid, MidiNote, TabNote, Tuning, CELLS_PER_BEAT, MAX_FRET};

/// Nombre de cases par ligne de tablature.
pub const CELLS_PER_LINE: i64 = 48;

/// Résolution de l'histogramme d'attaques (s).
const BIN_SECONDS: f64 = 0.01;
/// Pulsation minimale prise en compte (300 BPM).
const MIN_BEAT: f64 = 0.2;
/// Pulsation maximale prise en compte (60 BPM).
const MAX_BEAT: f64 = 1.0;

const NOTE_NAMES: [&str; 12] = [
    "C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B",
];

/// Nom de note (sans octave) d'une hauteur MIDI, ex. 65 -> "F".
pub fn pitch_name(pitch: i32) -> &'static str {
    NOTE_NAMES[pitch.rem_euclid(12) as usize]
}

/// Noms des cordes, de la plus grave à la plus aiguë.
///
/// La corde aiguë s'écrit en minuscule quand c'est un mi ("e"), convention des
/// tablatures ASCII.
pub fn tuning_names(tuning: &Tuning) -> [String; 6] {
    let mut names = tuning.map(|pitch| pitch_name(pitch).to_string());
    if names[5] == "E" {
        names[5] = "e".to_string();
    }
    names
}

/// Choisit (corde, frette) pour une hauteur MIDI, hors cordes déjà utilisées.
///
/// On prend la frette la plus basse possible, et à frette égale la corde la plus
/// grave. `None` si la note est hors de la tessiture de la guitare.
pub fn assign_string_fret(
    pitch: i32,
    tuning: &Tuning,
    used_strings: &[usize],
) -> Option<(usize, i32)> {
    let mut best: Option<(usize, i32)> = None;
    for (string, open_pitch) in tuning.iter().enumerate() {
        if used_strings.contains(&string) {
            continue;
        }
        let fret = pitch - open_pitch;
        if !(0..=MAX_FRET).contains(&fret) {
            continue;
        }
        match best {
            Some((_, best_fret)) if best_fret <= fret => {}
            _ => best = Some((string, fret)),
        }
    }
    best
}

/// Estime la durée d'une case par autocorrélation des attaques.
///
/// Une case vaut un quart de pulsation (double croche). Retourne 0,25 s si le
/// morceau a moins de 4 attaques distinctes. Sert de repli quand l'audio n'est
/// pas disponible pour un beat tracking.
pub fn estimate_cell_duration(onsets: &[f64]) -> f64 {
    let mut distinct: Vec<f64> = onsets
        .iter()
        .map(|time| (time * 1000.0).round_ties_even() / 1000.0)
        .collect();
    distinct.sort_by(|a, b| a.partial_cmp(b).unwrap());
    distinct.dedup();
    if distinct.len() < 4 {
        return 0.25;
    }
    let last = distinct[distinct.len() - 1];
    let size = ((last / BIN_SECONDS) as i64 + 1).max(0) as usize;
    let mut hist = vec![0_i64; size];
    for time in &distinct {
        let bin = (*time / BIN_SECONDS) as i64;
        if bin >= 0 && (bin as usize) < size {
            hist[bin as usize] += 1;
        }
    }
    let first_lag = (MIN_BEAT / BIN_SECONDS) as usize;
    let last_lag = (MAX_BEAT / BIN_SECONDS) as usize;
    let mut best = 0_i64;
    let mut scores: Vec<(usize, i64)> = Vec::with_capacity(last_lag + 1 - first_lag);
    for lag in first_lag..=last_lag {
        let mut score = 0_i64;
        if size > lag {
            for index in 0..size - lag {
                score += hist[index] * hist[index + lag];
            }
        }
        best = best.max(score);
        scores.push((lag, score));
    }
    let threshold = 0.9 * best as f64;
    let lag = scores
        .iter()
        .find(|(_, score)| *score as f64 >= threshold)
        .map(|(lag, _)| *lag)
        .unwrap_or(first_lag);
    lag as f64 * BIN_SECONDS / CELLS_PER_BEAT as f64
}

/// Construit les notes de tablature à partir des notes MIDI et de la grille.
pub fn extract_notes(midi: &[MidiNote], tuning: &Tuning, grid: &Grid) -> Vec<TabNote> {
    // Une hauteur par (case, hauteur) : min(début) et max(fin) des doublons.
    let mut by_cell: BTreeMap<i64, BTreeMap<i32, (f64, f64)>> = BTreeMap::new();
    for note in midi {
        // Les notes avant le premier beat sont ramenées en case 0.
        let cell = grid.cell_for_time(note.start).max(0);
        let pitches = by_cell.entry(cell).or_default();
        let span = pitches.entry(note.pitch).or_insert((note.start, note.end));
        span.0 = span.0.min(note.start);
        span.1 = span.1.max(note.end);
    }
    let mut notes = Vec::new();
    for (cell, pitches) in &by_cell {
        let mut used_strings: Vec<usize> = Vec::new();
        // Les notes les plus aiguës occupent d'abord les cordes qu'elles peuvent atteindre.
        for (pitch, (start, end)) in pitches.iter().rev() {
            if let Some((string, fret)) = assign_string_fret(*pitch, tuning, &used_strings) {
                used_strings.push(string);
                notes.push(TabNote {
                    start: *start,
                    end: *end,
                    pitch: *pitch,
                    string,
                    fret,
                    cell: *cell,
                    harmonic: false,
                });
            }
        }
    }
    notes.sort_by(|a, b| a.cell.cmp(&b.cell).then(b.pitch.cmp(&a.pitch)));
    notes
}

/// Regroupe les notes par case de la grille, dans l'ordre de `notes`.
pub fn build_cells(notes: &[TabNote]) -> BTreeMap<i64, Vec<&TabNote>> {
    let mut cells: BTreeMap<i64, Vec<&TabNote>> = BTreeMap::new();
    for note in notes {
        cells.entry(note.cell).or_default().push(note);
    }
    cells
}

/// Rend la tablature ASCII, une case par double croche.
///
/// `tempo_bpm` n'apparaît dans l'en-tête que s'il est fini et strictement
/// positif (pas de tempo connu). Un `beats_per_bar` nul est ignoré, comme le
/// test de véracité du moteur Python.
pub fn render_ascii(
    notes: &[TabNote],
    tuning: &Tuning,
    beats_per_bar: Option<u8>,
    tempo_bpm: f64,
) -> String {
    if notes.is_empty() {
        return "Aucune note détectée.\n".to_string();
    }
    let cells = build_cells(notes);
    let names = tuning_names(tuning);
    let max_cell = cells.keys().next_back().copied().unwrap_or(0);
    // Une case de 4 caractères quand des harmoniques sont présentes (◇N).
    let width = if notes.iter().any(|note| note.harmonic) {
        4
    } else {
        3
    };
    let mut detail = "une case = double croche".to_string();
    if tempo_bpm.is_finite() && tempo_bpm > 0.0 {
        detail = format!("tempo médian ~{tempo_bpm:.0} BPM, {detail}");
    }
    if let Some(beats_per_bar) = beats_per_bar.filter(|value| *value > 0) {
        detail = format!("mesure {beats_per_bar}/4 estimée, {detail}");
    }
    let mut lines = vec![format!("# accordage {}, {detail}", names.join(" "))];
    for start in (0..=max_cell).step_by(CELLS_PER_LINE as usize) {
        if start != 0 {
            lines.push(String::new());
        }
        let end = (start + CELLS_PER_LINE).min(max_cell + 1);
        for string in (0..names.len()).rev() {
            let mut row = format!("{}|", names[string]);
            for cell in start..end {
                // Une corde ne porte qu'une note par case : la frette la plus haute.
                let on_string = cells.get(&cell).and_then(|in_cell| {
                    in_cell
                        .iter()
                        .copied()
                        .filter(|note| note.string == string)
                        .fold(None::<&TabNote>, |best, note| match best {
                            Some(previous) if previous.fret >= note.fret => Some(previous),
                            _ => Some(note),
                        })
                });
                match on_string {
                    Some(note) => {
                        let label = if note.harmonic {
                            format!("◇{}", note.fret)
                        } else {
                            note.fret.to_string()
                        };
                        row.push_str(&format!("{:>width$}-", label, width = width - 1));
                    }
                    None => row.push_str(&"-".repeat(width)),
                }
            }
            lines.push(row);
        }
    }
    lines.join("\n") + "\n"
}

#[cfg(test)]
mod tests {
    use super::*;
    use auto_sheet_model::STANDARD_TUNING;

    fn note(cell: i64, pitch: i32, string: usize, fret: i32) -> TabNote {
        TabNote {
            start: 0.0,
            end: 0.0,
            pitch,
            string,
            fret,
            cell,
            harmonic: false,
        }
    }

    #[test]
    fn open_strings_and_ranges() {
        assert_eq!(assign_string_fret(64, &STANDARD_TUNING, &[]), Some((5, 0)));
        assert_eq!(assign_string_fret(40, &STANDARD_TUNING, &[]), Some((0, 0)));
        assert_eq!(assign_string_fret(88, &STANDARD_TUNING, &[]), Some((5, 24)));
        assert_eq!(assign_string_fret(89, &STANDARD_TUNING, &[]), None);
        assert_eq!(assign_string_fret(30, &STANDARD_TUNING, &[]), None);
    }

    #[test]
    fn lowest_fret_wins_and_used_strings_are_skipped() {
        // Do4 (60) : frette 1 sur la corde de Si, frette 5 sur celle de Sol.
        assert_eq!(assign_string_fret(60, &STANDARD_TUNING, &[]), Some((4, 1)));
        assert_eq!(assign_string_fret(60, &STANDARD_TUNING, &[4]), Some((3, 5)));
        let all: Vec<usize> = (0..6).collect();
        assert_eq!(assign_string_fret(60, &STANDARD_TUNING, &all), None);
    }

    #[test]
    fn tuning_names_uses_lowercase_high_e() {
        assert_eq!(
            tuning_names(&STANDARD_TUNING),
            ["E", "A", "D", "G", "B", "e"]
        );
    }

    #[test]
    fn empty_notes_render_a_message() {
        assert_eq!(
            render_ascii(&[], &STANDARD_TUNING, Some(4), 120.0),
            "Aucune note détectée.\n"
        );
    }

    #[test]
    fn harmonics_widen_the_cell_and_prefix_the_fret() {
        let mut notes = vec![note(0, 50, 5, 5)];
        let plain = render_ascii(&notes, &STANDARD_TUNING, None, 120.0);
        assert_eq!(plain.lines().nth(1), Some("e| 5-"));
        notes[0].harmonic = true;
        let harmonic = render_ascii(&notes, &STANDARD_TUNING, None, 120.0);
        assert_eq!(harmonic.lines().nth(1), Some("e| ◇5-"));
    }
}

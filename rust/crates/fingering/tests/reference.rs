
use std::collections::BTreeMap;

use autogamme_fingering::{optimize, FingeringOptions};
use autogamme_model::{TabNote, Tuning};

const KOYUNBABA: &str = include_str!("fixtures/koyunbaba.json");
const PORRO: &str = include_str!("fixtures/porro.json");

const MIN_TRAVEL_GAIN: f64 = 0.15;

fn fixture(raw: &str) -> (Vec<TabNote>, Tuning) {
    let value: serde_json::Value = serde_json::from_str(raw).expect("fixture JSON");
    let mut tuning = autogamme_model::STANDARD_TUNING;
    for (index, item) in value["tuning"]
        .as_array()
        .expect("accordage")
        .iter()
        .enumerate()
    {
        tuning[index] = item.as_i64().expect("hauteur") as i32;
    }
    let notes = value["notes"]
        .as_array()
        .expect("notes")
        .iter()
        .map(|item| {
            let cell = item[0].as_i64().expect("case");
            let string = item[1].as_i64().expect("corde") as usize;
            let fret = item[2].as_i64().expect("frette") as i32;
            let start = cell as f64 * 0.125;
            TabNote {
                start,
                end: start + 0.12,
                pitch: tuning[string] + fret,
                string,
                fret,
                cell,
                harmonic: false,
            }
        })
        .collect();
    (notes, tuning)
}

fn by_cell(notes: &[TabNote]) -> BTreeMap<i64, Vec<TabNote>> {
    let mut map: BTreeMap<i64, Vec<TabNote>> = BTreeMap::new();
    for note in notes {
        map.entry(note.cell).or_default().push(*note);
    }
    map
}

fn position(group: &[TabNote]) -> Option<i32> {
    group
        .iter()
        .filter(|note| note.fret > 0)
        .map(|note| note.fret)
        .min()
}

fn hand_travel(notes: &[TabNote]) -> f64 {
    let mut travel = 0.0;
    let mut previous: Option<i32> = None;
    for group in by_cell(notes).values() {
        if let Some(current) = position(group) {
            if let Some(previous) = previous {
                travel += (current - previous).abs() as f64;
            }
            previous = Some(current);
        }
    }
    travel
}

fn median_fret(notes: &[TabNote]) -> f64 {
    let mut frets: Vec<i32> = notes.iter().map(|note| note.fret).collect();
    frets.sort_unstable();
    frets[frets.len() / 2] as f64
}

fn high_frets(notes: &[TabNote]) -> usize {
    notes.iter().filter(|note| note.fret > 12).count()
}

fn fret_spread(group: &[TabNote], options: &FingeringOptions) -> Option<i32> {
    let frets: Vec<i32> = group
        .iter()
        .filter(|note| note.fret > 0 && note.fret <= options.max_fret)
        .map(|note| note.fret)
        .collect();
    match (frets.iter().min(), frets.iter().max()) {
        (Some(low), Some(high)) => Some(high - low),
        _ => None,
    }
}

#[test]
fn reference_excerpts_gain_travel_without_climbing() {
    println!(
        "{:<12} {:>6} {:>16} {:>14} {:>12}",
        "extrait", "notes", "déplacement", "frette médiane", "cases > 12"
    );
    for (label, raw) in [("koyunbaba", KOYUNBABA), ("porro", PORRO)] {
        let (notes, tuning) = fixture(raw);
        let optimized = optimize(&notes, &tuning, &FingeringOptions::default());
        assert_eq!(optimized.len(), notes.len(), "{label} : aucune note perdue");

        let travel = hand_travel(&notes);
        let gained = hand_travel(&optimized);
        let median = median_fret(&optimized);
        let high = high_frets(&optimized);
        println!(
            "{label:<12} {:>6} {:>7.0} -> {:<6.0} {:>5.0} -> {:<8.0} {:>5} -> {:<5}",
            notes.len(),
            travel,
            gained,
            median_fret(&notes),
            median,
            high_frets(&notes),
            high
        );

        assert!(
            gained <= travel * (1.0 - MIN_TRAVEL_GAIN),
            "{label} : déplacement {travel:.0} -> {gained:.0}, moins de 15 % gagnés"
        );
        assert!(
            high <= high_frets(&notes),
            "{label} : {high} notes au-delà de la douzième case contre {} au glouton",
            high_frets(&notes)
        );
        assert!(median <= 5.0, "{label} : frette médiane {median}");
    }
}

#[test]
fn reference_excerpts_stay_playable() {
    for (label, raw) in [("koyunbaba", KOYUNBABA), ("porro", PORRO)] {
        let (notes, tuning) = fixture(raw);
        let options = FingeringOptions::default();
        let optimized = optimize(&notes, &tuning, &options);
        for (before, after) in notes.iter().zip(optimized.iter()) {
            assert_eq!(after.pitch, tuning[after.string] + after.fret);
            assert_eq!(after.pitch, before.pitch, "{label} : hauteur changée");
            assert_eq!(after.cell, before.cell, "{label} : case changée");
            assert_eq!(after.start, before.start);
            assert_eq!(after.end, before.end);
        }
        for (cell, group) in by_cell(&notes) {
            let mut strings: Vec<usize> = group.iter().map(|note| note.string).collect();
            let total = strings.len();
            strings.sort_unstable();
            strings.dedup();
            assert_eq!(
                strings.len(),
                total,
                "{label} case {cell} : corde en double"
            );
            if fret_spread(&group, &options).unwrap_or(0) > options.max_span {
                continue;
            }
            let optimized_group = &by_cell(&optimized)[&cell];
            let mut strings: Vec<usize> = optimized_group.iter().map(|note| note.string).collect();
            let total = strings.len();
            strings.sort_unstable();
            strings.dedup();
            assert_eq!(
                strings.len(),
                total,
                "{label} case {cell} : corde en double après optimisation"
            );
            if let Some(spread) = fret_spread(optimized_group, &options) {
                assert!(
                    spread <= options.max_span,
                    "{label} case {cell} : écart {spread} supérieur à {}",
                    options.max_span
                );
            }
        }
    }
}

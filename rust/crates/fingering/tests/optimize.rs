//! Tests de l'optimiseur de doigté : parité sur les cordes à vide, refus des
//! positions hautes inutiles, stabilité de la main, aucune note perdue et
//! harmoniques préservées.

use std::path::Path;

use auto_sheet_fingering::{optimize, FingeringOptions};
use auto_sheet_model::{read_midi, Grid, TabNote, Tuning, STANDARD_TUNING};
use auto_sheet_tab::extract_notes;

fn note(cell: i64, pitch: i32, string: usize, fret: i32) -> TabNote {
    TabNote {
        start: cell as f64 * 0.125,
        end: cell as f64 * 0.125 + 0.12,
        pitch,
        string,
        fret,
        cell,
        harmonic: false,
    }
}

/// Position de main approchée d'une attaque : moyenne des frettes jouées.
fn mean_fret(notes: &[&TabNote]) -> f64 {
    if notes.is_empty() {
        return 0.0;
    }
    let total: i32 = notes.iter().map(|note| note.fret).sum();
    total as f64 / notes.len() as f64
}

/// Somme des déplacements de main entre attaques successives.
fn hand_travel(notes: &[TabNote]) -> f64 {
    let mut by_cell: std::collections::BTreeMap<i64, Vec<&TabNote>> = Default::default();
    for note in notes {
        by_cell.entry(note.cell).or_default().push(note);
    }
    let mut travel = 0.0;
    let mut previous: Option<f64> = None;
    for cell in by_cell.values() {
        let position = mean_fret(cell);
        if let Some(previous) = previous {
            travel += (position - previous).abs();
        }
        previous = Some(position);
    }
    travel
}

#[test]
fn open_string_fixture_is_unchanged() {
    let path = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../fixtures/tiny.mid");
    let midi = read_midi(&path).expect("tiny.mid lisible");
    let grid = Grid::uniform(0.125);
    let greedy = extract_notes(&midi, &STANDARD_TUNING, &grid);
    assert_eq!(greedy.len(), 6, "six notes dans tiny.mid");
    assert!(greedy.iter().all(|note| note.fret == 0), "cordes à vide");

    let optimized = optimize(&greedy, &STANDARD_TUNING, &FingeringOptions::default());
    assert_eq!(optimized, greedy, "les cordes à vide ne bougent pas");
}

#[test]
fn chord_playable_at_position_two_does_not_jump_to_twelve() {
    let tuning = STANDARD_TUNING;
    // Fa dièse majeur (F#3, A#3, C#4, F#4) : lisible en position 2 (frettes 2
    // à 4) comme en position 11 à 14 sur les cordes graves.
    let pitches = [(54, 0_usize, 14), (58, 1, 13), (61, 2, 11), (66, 3, 11)];
    let notes: Vec<TabNote> = pitches
        .iter()
        .map(|(pitch, string, fret)| note(0, *pitch, *string, *fret))
        .collect();

    let optimized = optimize(&notes, &tuning, &FingeringOptions::default());
    assert_eq!(optimized.len(), notes.len());
    let highest = optimized.iter().map(|note| note.fret).max().unwrap();
    assert!(
        highest <= 5,
        "l'accord doit rester en position basse, frette max {highest}"
    );
    let mut strings: Vec<usize> = optimized.iter().map(|note| note.string).collect();
    strings.sort_unstable();
    strings.dedup();
    assert_eq!(strings.len(), notes.len(), "une corde par note");
    for note in &optimized {
        assert_eq!(note.pitch, tuning[note.string] + note.fret);
    }
}

#[test]
fn wide_leap_phrase_minimises_hand_movement() {
    let tuning = STANDARD_TUNING;
    // Doigté glouton : tout sur la corde de mi aigu, d'où un saut de 7 à 2.
    let notes = vec![
        note(0, 71, 5, 7),
        note(4, 73, 5, 9),
        note(8, 71, 5, 7),
        note(12, 66, 5, 2),
    ];
    let before = hand_travel(&notes);
    let optimized = optimize(&notes, &tuning, &FingeringOptions::default());
    let after = hand_travel(&optimized);

    assert_eq!(optimized.len(), notes.len());
    assert!(after < before, "déplacements avant {before}, après {after}");
    let last = optimized
        .iter()
        .find(|note| note.cell == 12)
        .expect("dernière attaque présente");
    assert!(
        last.fret >= 5,
        "la phrase ne redescend pas en position 2 (frette {})",
        last.fret
    );
    for note in &optimized {
        assert_eq!(note.pitch, tuning[note.string] + note.fret);
    }
}

#[test]
fn no_note_is_lost() {
    let tuning = STANDARD_TUNING;
    // 90 dépasse la tessiture (64 + 19) : la note doit survivre telle quelle.
    let notes = vec![
        note(0, 90, 5, 26),
        note(0, 52, 2, 2),
        note(4, 57, 3, 2),
        note(8, 64, 5, 0),
    ];
    let optimized = optimize(&notes, &tuning, &FingeringOptions::default());

    assert_eq!(optimized.len(), notes.len(), "aucune note perdue");
    for (before, after) in notes.iter().zip(optimized.iter()) {
        assert_eq!(after.pitch, before.pitch, "hauteur conservée");
        assert_eq!(after.cell, before.cell, "case conservée");
        assert_eq!(after.start, before.start);
        assert_eq!(after.end, before.end);
        assert_eq!(after.harmonic, before.harmonic);
        assert_eq!(after.pitch, tuning[after.string] + after.fret);
    }
    let impossible = optimized
        .iter()
        .find(|note| note.pitch == 90)
        .expect("note hors tessiture conservée");
    assert_eq!(
        (impossible.string, impossible.fret),
        (5, 26),
        "note impossible : attribution d'entrée gardée"
    );
}

#[test]
fn harmonic_keeps_its_fret_and_flag() {
    let tuning = STANDARD_TUNING;
    // Harmonique naturelle de sol à la douzième (55 + 12) sur la corde de sol.
    let mut harmonic = note(0, 67, 3, 12);
    harmonic.harmonic = true;
    let notes = vec![harmonic, note(0, 59, 4, 0)];

    let optimized = optimize(&notes, &tuning, &FingeringOptions::default());
    let after = optimized
        .iter()
        .find(|note| note.harmonic)
        .expect("harmonique conservée");
    assert_eq!(after.string, 3, "corde de l'harmonique conservée");
    assert_eq!(after.fret, 12, "frette de l'harmonique conservée");
    assert_eq!(after.pitch, 67);
    assert_eq!(optimized.len(), notes.len());
}

#[test]
fn empty_input_returns_empty() {
    assert!(optimize(&[], &STANDARD_TUNING, &FingeringOptions::default()).is_empty());
}

#[test]
fn hand_covers_its_position_upwards_only() {
    // Fa5 n'a que les frettes 13 et 18 ; avec une main qui couvrirait aussi vers
    // le bas, le fa3 resterait en case 7 et l'attaque tiendrait dans un écart de
    // six cases. Avec une main qui ne couvre que vers le haut, il doit monter en
    // douzième pour tenir sous la même main.
    let tuning = STANDARD_TUNING;
    let options = FingeringOptions::default();
    let notes = vec![note(0, 52, 1, 7), note(0, 77, 5, 13)];

    let optimized = optimize(&notes, &tuning, &options);
    let frets: Vec<i32> = optimized.iter().map(|note| note.fret).collect();
    let spread = frets.iter().max().unwrap() - frets.iter().min().unwrap();
    assert!(
        spread <= options.max_span,
        "écart de {spread} cases entre {frets:?}, au-delà de {}",
        options.max_span
    );
    for note in &optimized {
        assert_eq!(note.pitch, tuning[note.string] + note.fret);
    }
}

#[test]
fn non_standard_tuning_stays_consistent() {
    // Accordage de Koyunbaba : Ré La Ré La Ré Fa.
    let tuning: Tuning = [38, 45, 50, 57, 62, 65];
    let notes = vec![note(0, 62, 4, 0), note(4, 69, 4, 7), note(8, 65, 5, 0)];
    let optimized = optimize(&notes, &tuning, &FingeringOptions::default());
    for note in &optimized {
        assert_eq!(note.pitch, tuning[note.string] + note.fret);
        assert!(note.fret >= 0 && note.fret <= 19);
    }
}

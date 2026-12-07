//! Tests d'intégration du crate tab : comparaison aux fixtures d'or produites
//! par le moteur Python (src/auto_sheet/tab.py).

use std::path::PathBuf;

use auto_sheet_model::{read_midi, Grid, MidiNote, TabNote, STANDARD_TUNING};
use auto_sheet_tab::{
    assign_string_fret, build_cells, estimate_cell_duration, extract_notes, render_ascii,
};

const KOYUNBABA: [i32; 6] = [38, 45, 50, 57, 62, 65];

fn fixtures() -> PathBuf {
    PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../fixtures")
}

fn midi_note(start: f64, end: f64, pitch: i32) -> MidiNote {
    MidiNote { start, end, pitch }
}

fn tab_note(cell: i64, pitch: i32, string: usize, fret: i32) -> TabNote {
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
fn golden_tiny_midi_matches_expected_tab() {
    let midi = read_midi(&fixtures().join("tiny.mid")).expect("lecture de tiny.mid");
    let grid = Grid::uniform(0.125);
    let notes = extract_notes(&midi, &STANDARD_TUNING, &grid);
    let rendered = render_ascii(&notes, &STANDARD_TUNING, Some(4), grid.tempo_bpm(None));
    let expected = std::fs::read_to_string(fixtures().join("expected_tab.txt")).expect("fixture");
    assert_eq!(rendered, expected);
}

#[test]
fn golden_tiny_midi_is_six_open_strings() {
    let midi = read_midi(&fixtures().join("tiny.mid")).expect("lecture de tiny.mid");
    let grid = Grid::uniform(0.125);
    let notes = extract_notes(&midi, &STANDARD_TUNING, &grid);
    let placement: Vec<(i64, i32, usize, i32)> = notes
        .iter()
        .map(|note| (note.cell, note.pitch, note.string, note.fret))
        .collect();
    assert_eq!(
        placement,
        [
            (0, 40, 0, 0),
            (4, 45, 1, 0),
            (8, 50, 2, 0),
            (12, 55, 3, 0),
            (16, 59, 4, 0),
            (20, 64, 5, 0),
        ]
    );
}

#[test]
fn open_strings_use_the_lowest_possible_fret() {
    for (string, pitch) in STANDARD_TUNING.iter().enumerate() {
        assert_eq!(
            assign_string_fret(*pitch, &STANDARD_TUNING, &[]),
            Some((string, 0))
        );
    }
    // Do4 : frette 1 sur la corde de Si plutôt que 5 sur celle de Sol.
    assert_eq!(assign_string_fret(60, &STANDARD_TUNING, &[]), Some((4, 1)));
    // Hors tessiture : sous le mi grave, au-delà de la 24e frette.
    assert_eq!(assign_string_fret(39, &STANDARD_TUNING, &[]), None);
    assert_eq!(assign_string_fret(89, &STANDARD_TUNING, &[]), None);
    // Les cordes déjà prises sont exclues.
    assert_eq!(assign_string_fret(64, &STANDARD_TUNING, &[5]), Some((4, 5)));
}

#[test]
fn koyunbaba_tuning_places_high_e_and_open_d() {
    assert_eq!(assign_string_fret(65, &KOYUNBABA, &[]), Some((5, 0)));
    assert_eq!(assign_string_fret(64, &KOYUNBABA, &[]), Some((4, 2)));
}

#[test]
fn four_note_chord_uses_four_distinct_strings() {
    let midi = vec![
        midi_note(0.0, 0.5, 64),
        midi_note(0.0, 0.5, 65),
        midi_note(0.0, 0.5, 67),
        midi_note(0.0, 0.5, 71),
    ];
    let grid = Grid::uniform(0.25);
    let notes = extract_notes(&midi, &STANDARD_TUNING, &grid);
    let placement: Vec<(i32, usize, i32)> = notes
        .iter()
        .map(|note| (note.pitch, note.string, note.fret))
        .collect();
    assert_eq!(
        placement,
        [(71, 5, 7), (67, 4, 8), (65, 3, 10), (64, 2, 14)]
    );
    let mut strings: Vec<usize> = notes.iter().map(|note| note.string).collect();
    strings.sort_unstable();
    strings.dedup();
    assert_eq!(strings.len(), notes.len());
    assert!(notes.iter().all(|note| note.cell == 0));
}

#[test]
fn build_cells_groups_notes_by_cell() {
    let single = read_midi(&fixtures().join("tiny.mid")).expect("lecture de tiny.mid");
    let notes = extract_notes(&single, &STANDARD_TUNING, &Grid::uniform(0.125));
    let cells = build_cells(&notes);
    let keys: Vec<i64> = cells.keys().copied().collect();
    assert_eq!(keys, [0, 4, 8, 12, 16, 20]);
    assert!(cells.values().all(|in_cell| in_cell.len() == 1));

    // Un accord : une seule case, notes de la plus aiguë à la plus grave.
    let chord = vec![
        midi_note(0.0, 0.5, 64),
        midi_note(0.0, 0.5, 67),
        midi_note(0.0, 0.5, 71),
    ];
    let notes = extract_notes(&chord, &STANDARD_TUNING, &Grid::uniform(0.25));
    let cells = build_cells(&notes);
    assert_eq!(cells.len(), 1);
    let pitches: Vec<i32> = cells[&0].iter().map(|note| note.pitch).collect();
    assert_eq!(pitches, [71, 67, 64]);
}

#[test]
fn render_wraps_every_48_cells() {
    let notes = vec![tab_note(48, 52, 0, 12)];
    let rendered = render_ascii(&notes, &STANDARD_TUNING, None, 120.0);
    let lines: Vec<&str> = rendered.lines().collect();
    let labels: Vec<&str> = lines[1..7].iter().map(|line| &line[..2]).collect();
    assert_eq!(labels, ["e|", "B|", "G|", "D|", "A|", "E|"]);
    assert_eq!(lines[7], "");
    assert_eq!(
        lines[8..14],
        ["e|---", "B|---", "G|---", "D|---", "A|---", "E|12-"]
    );
}

#[test]
fn duplicate_pitches_per_cell_are_merged_and_negative_cells_clamped() {
    let midi = vec![
        midi_note(0.06, 0.2, 64),
        midi_note(0.0, 0.5, 64),
        midi_note(-0.24, -0.1, 40),
    ];
    let grid = Grid::uniform(0.125);
    let notes = extract_notes(&midi, &STANDARD_TUNING, &grid);
    assert_eq!(notes.len(), 2);
    let high = notes.iter().find(|note| note.pitch == 64).unwrap();
    assert_eq!((high.cell, high.string, high.fret), (0, 5, 0));
    assert_eq!((high.start, high.end), (0.0, 0.5));
    let low = notes.iter().find(|note| note.pitch == 40).unwrap();
    assert_eq!((low.cell, low.string, low.fret), (0, 0, 0));
}

#[test]
fn cell_duration_comes_from_onset_autocorrelation() {
    // Attaques toutes les 0,25 s : pulsation 0,25 s, case = 0,0625 s.
    let onsets: Vec<f64> = (0..8).map(|index| index as f64 * 0.25).collect();
    assert_eq!(estimate_cell_duration(&onsets), 0.0625);
    // Attaques toutes les 0,5 s : case = 0,125 s.
    let onsets: Vec<f64> = (0..6).map(|index| index as f64 * 0.5).collect();
    assert_eq!(estimate_cell_duration(&onsets), 0.125);
    // Moins de 4 attaques distinctes : repli sur 0,25 s.
    assert_eq!(estimate_cell_duration(&[0.0, 0.5]), 0.25);
    assert_eq!(estimate_cell_duration(&[0.0, 0.001, 0.002]), 0.25);
}

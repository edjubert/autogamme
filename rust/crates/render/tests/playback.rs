//! MIDI de lecture : comparaison aux notes de référence de `tiny.mid`.

use std::path::PathBuf;

use anyhow::Result;
use auto_sheet_model::{read_midi, Grid, MidiNote, TabNote, STANDARD_TUNING};
use auto_sheet_render::write_playback_midi;
use serde::Deserialize;

#[derive(Debug, Deserialize)]
struct ExpectedNote {
    start: f64,
    pitch: i32,
}

fn fixtures() -> PathBuf {
    PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../fixtures")
}

/// Notes de tablature de `tiny.mid`, placées sur une grille uniforme de 0,125 s.
fn tab_notes(midi: &[MidiNote], grid: &Grid) -> Vec<TabNote> {
    auto_sheet_tab::extract_notes(midi, &STANDARD_TUNING, grid)
}

#[test]
fn playback_midi_matches_reference_notes() -> Result<()> {
    let midi_notes = read_midi(&fixtures().join("tiny.mid"))?;
    assert_eq!(midi_notes.len(), 6, "notes de tiny.mid");
    let grid = Grid::uniform(0.125);
    let notes = tab_notes(&midi_notes, &grid);
    assert_eq!(notes.len(), midi_notes.len(), "notes de tablature");

    let out = std::env::temp_dir().join("auto_sheet_render_playback.mid");
    write_playback_midi(&notes, &grid, &STANDARD_TUNING, &out)?;

    let produced = read_midi(&out)?;
    let expected: Vec<ExpectedNote> = serde_json::from_str(&std::fs::read_to_string(
        fixtures().join("expected_playback_notes.json"),
    )?)?;

    assert_eq!(produced.len(), expected.len(), "nombre de notes du MIDI");
    for (index, (got, want)) in produced.iter().zip(expected.iter()).enumerate() {
        assert_eq!(got.pitch, want.pitch, "hauteur de la note {index}");
        assert!(
            (got.start - want.start).abs() <= 0.001,
            "début de la note {index} : {} au lieu de {}",
            got.start,
            want.start
        );
    }
    assert!(
        produced.iter().all(|note| note.end > note.start),
        "chaque note doit avoir une durée positive"
    );

    std::fs::remove_file(&out).ok();
    Ok(())
}

#[test]
fn playback_extends_short_notes_to_sixty_percent_of_the_cell() -> Result<()> {
    let grid = Grid::uniform(0.125);
    let notes = vec![TabNote {
        start: 0.0,
        end: 0.01,
        pitch: STANDARD_TUNING[0],
        string: 0,
        fret: 0,
        cell: 0,
        harmonic: false,
    }];

    let out = std::env::temp_dir().join("auto_sheet_render_playback_short.mid");
    write_playback_midi(&notes, &grid, &STANDARD_TUNING, &out)?;

    let produced = read_midi(&out)?;
    assert_eq!(produced.len(), 1);
    // Case de 0,125 s : la note dure au moins 60 % de la case, soit 0,075 s.
    assert!((produced[0].start - 0.0).abs() <= 0.001, "début");
    assert!(
        (produced[0].end - produced[0].start - 0.075).abs() <= 0.001,
        "durée {} au lieu de 0,075 s",
        produced[0].end - produced[0].start
    );

    std::fs::remove_file(&out).ok();
    Ok(())
}

#[test]
fn overlapping_same_pitch_notes_are_clipped() -> Result<()> {
    use auto_sheet_model::{TabNote, Tuning};
    let grid = Grid::uniform(0.25);
    let tuning: Tuning = [40, 45, 50, 55, 59, 64];
    let notes = vec![
        TabNote { start: 0.0, end: 0.40, pitch: 40, string: 0, fret: 0, cell: 0, harmonic: false },
        TabNote { start: 0.25, end: 0.65, pitch: 40, string: 0, fret: 0, cell: 1, harmonic: false },
    ];
    let directory = tempfile::tempdir()?;
    let path = directory.path().join("clip.mid");
    auto_sheet_render::write_playback_midi(&notes, &grid, &tuning, &path)?;
    let played = read_midi(&path)?;
    let mut sorted = played.clone();
    sorted.sort_by(|a, b| a.start.partial_cmp(&b.start).unwrap());
    assert!(sorted[0].end <= sorted[1].start - 0.009);
    Ok(())
}

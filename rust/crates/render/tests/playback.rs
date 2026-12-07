//! MIDI de lecture : comparaison aux notes de référence de `tiny.mid`.

use std::path::PathBuf;

use anyhow::Result;
use auto_sheet_model::{read_midi, Grid, MidiNote, TabNote, MAX_FRET, STANDARD_TUNING};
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
///
/// La référence est `auto_sheet_tab::extract_notes`. Tant que ce crate est un
/// stub (`todo!()`), on retombe sur le même mapping pour ce cas simple : une
/// note par case, frette = hauteur - corde à vide la plus grave.
fn tab_notes(midi: &[MidiNote], grid: &Grid) -> Vec<TabNote> {
    if let Ok(notes) =
        std::panic::catch_unwind(|| auto_sheet_tab::extract_notes(midi, &STANDARD_TUNING, grid))
    {
        return notes;
    }
    midi.iter()
        .filter_map(|note| {
            let (string, fret) = (0..STANDARD_TUNING.len())
                .filter_map(|string| {
                    let fret = note.pitch - STANDARD_TUNING[string];
                    (0..=MAX_FRET).contains(&fret).then_some((string, fret))
                })
                .min_by_key(|(string, fret)| (*fret, *string))?;
            Some(TabNote {
                start: note.start,
                end: note.end,
                pitch: note.pitch,
                string,
                fret,
                cell: grid.cell_for_time(note.start).max(0),
                harmonic: false,
            })
        })
        .collect()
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

//! MIDI de lecture : comparaison aux notes de référence de `tiny.mid`.

use std::collections::BTreeMap;
use std::path::Path;
use std::path::PathBuf;

use anyhow::{Context, Result};
use auto_sheet_model::{read_midi, Grid, MidiNote, TabNote, MAX_FRET, STANDARD_TUNING};
use auto_sheet_render::write_playback_midi;
use midly::{MetaMessage, MidiMessage, Smf, Timing, TrackEventKind};
use serde::Deserialize;

#[derive(Debug, Deserialize)]
struct ExpectedNote {
    start: f64,
    pitch: i32,
}

fn fixtures() -> PathBuf {
    PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../fixtures")
}

/// Lit un MIDI en tolérant les note off encodés en `NoteOn` vélocité 0.
///
/// `auto_sheet_model::read_midi` ne ferme les notes que sur un vrai `NoteOff` :
/// il relit sans problème le MIDI produit ici (qui en écrit), mais il ne voit
/// aucune note dans `tiny.mid`, qui suit la convention NoteOn vélocité 0. Le
/// contrat du modèle n'est pas modifiable depuis ce crate : d'où ce lecteur
/// local, réservé aux tests.
fn read_tolerant_midi(path: &Path) -> Result<Vec<MidiNote>> {
    let data = std::fs::read(path).with_context(|| format!("lecture de {}", path.display()))?;
    let smf = Smf::parse(&data).context("MIDI illisible")?;
    let ticks_per_beat = match smf.header.timing {
        Timing::Metrical(ticks) => ticks.as_int() as f64,
        Timing::Timecode(fps, sub) => (fps.as_f32() * sub as f32) as f64,
    };
    let mut notes = Vec::new();
    for track in &smf.tracks {
        let mut absolute = 0_u64;
        let mut tempo_us = 500_000.0_f64;
        let mut active: BTreeMap<(u8, u8), f64> = BTreeMap::new();
        for event in track {
            absolute += event.delta.as_int() as u64;
            let seconds = absolute as f64 / ticks_per_beat * (tempo_us / 1_000_000.0);
            match event.kind {
                TrackEventKind::Meta(MetaMessage::Tempo(tempo)) => {
                    tempo_us = tempo.as_int() as f64;
                }
                TrackEventKind::Midi { channel, message } => match message {
                    MidiMessage::NoteOn { key, vel } if vel.as_int() > 0 => {
                        active.insert((channel.as_int(), key.as_int()), seconds);
                    }
                    MidiMessage::NoteOn { key, .. } | MidiMessage::NoteOff { key, .. } => {
                        let id = (channel.as_int(), key.as_int());
                        if let Some(start) = active.remove(&id) {
                            notes.push(MidiNote {
                                start,
                                end: seconds,
                                pitch: key.as_int() as i32,
                            });
                        }
                    }
                    _ => {}
                },
                _ => {}
            }
        }
    }
    notes.sort_by(|a, b| {
        a.start
            .partial_cmp(&b.start)
            .expect("début de note non fini")
            .then(a.pitch.cmp(&b.pitch))
    });
    Ok(notes)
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
    let midi_notes = read_tolerant_midi(&fixtures().join("tiny.mid"))?;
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

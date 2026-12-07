//! Contrainte souple de position de main par fenêtres observées sur la vidéo.
//!
//! Les fenêtres disent où la main gauche se trouve sur le manche, en frettes
//! décimales, avec une confiance et une dispersion. Elles ne disent rien des
//! cordes : elles ne pèsent que sur la position retenue par le Viterbi.

use auto_sheet_fingering::{
    optimize, optimize_with_observations, solve, FingeringOptions, HandObservation,
};
use auto_sheet_model::{Grid, TabNote, Tuning, STANDARD_TUNING};
use serde_json::Value;

const PORRO_VIDEO: &str = include_str!("fixtures/porro-video.json");

/// Une case par double croche de 0,25 s dans les tests synthétiques.
fn grid() -> Grid {
    Grid::uniform(0.25)
}

fn note(cell: i64, pitch: i32, string: usize, fret: i32) -> TabNote {
    TabNote {
        start: cell as f64 * 0.25,
        end: cell as f64 * 0.25 + 0.2,
        pitch,
        string,
        fret,
        cell,
        harmonic: false,
    }
}

fn observation(start: f64, end: f64, fret: f64, confidence: f64) -> HandObservation {
    HandObservation {
        start,
        end,
        fret,
        confidence,
        dispersion: 0.2,
    }
}

/// Phrase lue naturellement en position 2 : ré3 et la3 sur les cordes de ré et sol.
fn phrase_at_two() -> Vec<TabNote> {
    vec![
        note(0, 52, 2, 2),
        note(1, 57, 3, 2),
        note(2, 52, 2, 2),
        note(3, 57, 3, 2),
    ]
}

fn positions_of(
    notes: &[TabNote],
    options: &FingeringOptions,
    observations: &[HandObservation],
) -> Vec<i32> {
    solve(
        notes,
        &STANDARD_TUNING,
        options,
        Some(&grid()),
        observations,
    )
    .positions
    .into_iter()
    .map(|(_, position)| position)
    .collect()
}

#[test]
fn observation_moves_the_hand_to_the_video_position() {
    let notes = phrase_at_two();
    let grid = grid();

    let free = FingeringOptions::default();
    let natural = positions_of(&notes, &free, &[]);
    assert!(
        natural.iter().all(|position| *position == 2),
        "sans observation, la phrase se lit en position 2 : {natural:?}"
    );

    // Même phrase, mais la vidéo tient la main en frette 7 sur toute la durée.
    let forced = FingeringOptions {
        observation_weight: 4.0,
        ..FingeringOptions::default()
    };
    let windows = [observation(0.0, 0.8, 7.0, 1.0)];
    let observed = optimize_with_observations(&notes, &STANDARD_TUNING, &forced, &grid, &windows);
    let positions = solve(&notes, &STANDARD_TUNING, &forced, Some(&grid), &windows)
        .positions
        .into_iter()
        .map(|(_, position)| position)
        .collect::<Vec<_>>();
    assert!(
        positions.iter().all(|position| (*position - 7).abs() <= 1),
        "l'observation doit imposer la position 7 : {positions:?}"
    );
    for note in &observed {
        assert_eq!(note.pitch, STANDARD_TUNING[note.string] + note.fret);
    }
    assert_eq!(observed.len(), notes.len());
}

#[test]
fn confident_window_outweighs_a_weak_one() {
    let notes = phrase_at_two();
    let options = FingeringOptions {
        observation_weight: 4.0,
        ..FingeringOptions::default()
    };

    // Deux fenêtres qui se chevauchent et se contredisent : la position doit
    // suivre la plus confiante des deux.
    let strong_seven = [
        observation(0.0, 0.8, 7.0, 0.9),
        observation(0.0, 0.8, 2.0, 0.1),
    ];
    let positions = positions_of(&notes, &options, &strong_seven);
    assert!(
        positions.iter().all(|position| *position >= 5),
        "la fenêtre confiante en 7 doit l'emporter : {positions:?}"
    );

    let strong_two = [
        observation(0.0, 0.8, 7.0, 0.1),
        observation(0.0, 0.8, 2.0, 0.9),
    ];
    let positions = positions_of(&notes, &options, &strong_two);
    assert!(
        positions.iter().all(|position| *position <= 3),
        "inversées, les mêmes fenêtres gardent la main en 2 : {positions:?}"
    );
}

#[test]
fn without_observations_nothing_changes() {
    let notes = phrase_at_two();
    let grid = grid();
    let options = FingeringOptions {
        observation_weight: 5.0,
        ..FingeringOptions::default()
    };

    let reference = optimize(&notes, &STANDARD_TUNING, &options);
    let empty = optimize_with_observations(&notes, &STANDARD_TUNING, &options, &grid, &[]);
    assert_eq!(empty, reference, "observations vides = optimize");

    let elsewhere = optimize_with_observations(
        &notes,
        &STANDARD_TUNING,
        &options,
        &grid,
        &[observation(30.0, 32.0, 7.0, 1.0)],
    );
    assert_eq!(
        elsewhere, reference,
        "une fenêtre hors du morceau est ignorée"
    );

    let without_grid = solve(&notes, &STANDARD_TUNING, &options, None, &[]);
    assert_eq!(without_grid.notes, reference);
    assert_eq!(
        without_grid.positions,
        solve(&notes, &STANDARD_TUNING, &options, Some(&grid), &[]).positions
    );
}

struct PorroVideo {
    notes: Vec<TabNote>,
    tuning: Tuning,
    grid: Grid,
    windows: Vec<HandObservation>,
}

fn porro_video() -> PorroVideo {
    let value: Value = serde_json::from_str(PORRO_VIDEO).expect("fixture JSON");
    let mut tuning = STANDARD_TUNING;
    for (index, item) in value["tuning"]
        .as_array()
        .expect("accordage")
        .iter()
        .enumerate()
    {
        tuning[index] = item.as_i64().expect("hauteur") as i32;
    }
    let beats: Vec<f64> = value["beats"]
        .as_array()
        .expect("beats")
        .iter()
        .map(|item| item.as_f64().expect("temps"))
        .collect();
    let notes = value["notes"]
        .as_array()
        .expect("notes")
        .iter()
        .map(|item| {
            let cell = item[0].as_i64().expect("case");
            let string = item[1].as_i64().expect("corde") as usize;
            let fret = item[2].as_i64().expect("frette") as i32;
            let (start, end) = (cell as f64 * 0.1683, cell as f64 * 0.1683 + 0.16);
            TabNote {
                start,
                end,
                pitch: tuning[string] + fret,
                string,
                fret,
                cell,
                harmonic: false,
            }
        })
        .collect();
    let windows = value["windows"]
        .as_array()
        .expect("fenetres")
        .iter()
        .map(|item| HandObservation {
            start: item[0].as_f64().expect("debut"),
            end: item[1].as_f64().expect("fin"),
            fret: item[2].as_f64().expect("frette observee"),
            confidence: item[3].as_f64().expect("confiance"),
            dispersion: item[4].as_f64().expect("dispersion"),
        })
        .collect();
    PorroVideo {
        notes,
        tuning,
        grid: Grid::from_beats(beats),
        windows,
    }
}

/// Attaques couvertes par une fenêtre, et part de celles dont la position
/// retenue est à moins de deux frettes de l'observation.
fn agreement(
    result: &auto_sheet_fingering::Fingering,
    grid: &Grid,
    windows: &[HandObservation],
) -> (usize, usize) {
    let mut covered = 0;
    let mut close = 0;
    for (cell, position) in &result.positions {
        let time = grid.time_for_cell(*cell);
        let window = windows
            .iter()
            .find(|window| time >= window.start && time <= window.end);
        if let Some(window) = window {
            covered += 1;
            if (*position as f64 - window.fret).abs() <= 2.0 {
                close += 1;
            }
        }
    }
    (close, covered)
}

fn hand_travel(notes: &[TabNote]) -> f64 {
    let mut by_cell: std::collections::BTreeMap<i64, Vec<&TabNote>> = Default::default();
    for note in notes {
        by_cell.entry(note.cell).or_default().push(note);
    }
    let mut travel = 0.0;
    let mut previous: Option<i32> = None;
    for group in by_cell.values() {
        let position = group
            .iter()
            .filter(|note| note.fret > 0)
            .map(|note| note.fret)
            .min();
        if let Some(current) = position {
            if let Some(previous) = previous {
                travel += (current - previous).abs() as f64;
            }
            previous = Some(current);
        }
    }
    travel
}

#[test]
fn porro_excerpt_follows_the_video_without_climbing() {
    let fixture = porro_video();
    let free = FingeringOptions::default();
    let observed = FingeringOptions {
        observation_weight: 1.0,
        ..FingeringOptions::default()
    };

    let without = solve(
        &fixture.notes,
        &fixture.tuning,
        &free,
        Some(&fixture.grid),
        &fixture.windows,
    );
    let with = solve(
        &fixture.notes,
        &fixture.tuning,
        &observed,
        Some(&fixture.grid),
        &fixture.windows,
    );

    let (free_close, covered) = agreement(&without, &fixture.grid, &fixture.windows);
    let (observed_close, _) = agreement(&with, &fixture.grid, &fixture.windows);
    println!(
        "{:<10} {:>14} {:>10} {:>10} {:>12}",
        "poids", "accord vidéo", "déplacement", "médiane", "cases > 12"
    );
    for (label, result, close) in [
        ("lambda 0", &without, free_close),
        ("lambda 1", &with, observed_close),
    ] {
        println!(
            "{label:<10} {:>6}/{:<7} {:>10.0} {:>10} {:>12}",
            close,
            covered,
            hand_travel(&result.notes),
            median_fret(&result.notes),
            result.notes.iter().filter(|note| note.fret > 12).count()
        );
    }

    assert!(covered > 20, "l'extrait couvre {covered} attaques");
    assert!(
        free_close * 100 / covered < 30,
        "sans observation, {free_close}/{covered} attaques seulement collent à la vidéo"
    );
    assert!(
        observed_close * 100 / covered > 80,
        "avec observation, {observed_close}/{covered} attaques collent à la vidéo"
    );
    let high_before = without.notes.iter().filter(|note| note.fret > 12).count();
    let high_after = with.notes.iter().filter(|note| note.fret > 12).count();
    assert!(
        high_after <= high_before,
        "{high_after} notes au-delà de la douzième case contre {high_before} sans observation"
    );
    assert_eq!(with.notes.len(), fixture.notes.len(), "aucune note perdue");
    for (before, after) in fixture.notes.iter().zip(with.notes.iter()) {
        assert_eq!(after.pitch, before.pitch);
        assert_eq!(after.cell, before.cell);
        assert_eq!(after.pitch, fixture.tuning[after.string] + after.fret);
    }
}

fn median_fret(notes: &[TabNote]) -> i32 {
    let mut frets: Vec<i32> = notes.iter().map(|note| note.fret).collect();
    frets.sort_unstable();
    frets[frets.len() / 2]
}

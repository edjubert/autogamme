//! Structure du MusicXML : accords, silences, mesures vides, en-tête.

use auto_sheet_model::{Grid, TabNote, Tuning, STANDARD_TUNING};
use auto_sheet_musicxml::to_musicxml;

fn count(haystack: &str, needle: &str) -> usize {
    haystack.matches(needle).count()
}

/// Note de tablature sur une case, à l'accordage classique.
fn note(cell: i64, string: usize, fret: i32) -> TabNote {
    let grid = Grid::uniform(0.125);
    let (start, end) = grid.cell_span(cell);
    TabNote {
        start,
        end,
        pitch: STANDARD_TUNING[string] + fret,
        string,
        fret,
        cell,
        harmonic: false,
    }
}

fn render(notes: &[TabNote], bpm: f64, beats_per_bar: u8) -> String {
    to_musicxml(
        notes,
        &Grid::uniform(0.125),
        &STANDARD_TUNING,
        "Titre",
        bpm,
        beats_per_bar,
    )
}

/// Contenu de chaque `<note>` du document, dans l'ordre.
fn note_blocks(xml: &str) -> Vec<&str> {
    xml.split("<note>")
        .skip(1)
        .map(|block| block.split("</note>").next().unwrap_or(block))
        .collect()
}

#[test]
fn chord_members_are_grouped_and_measures_filled() {
    let notes = [
        note(0, 0, 0),  // Mi2
        note(0, 1, 2),  // Si2, même instant -> accord
        note(5, 2, 3),  // Fa3
        note(32, 5, 0), // Mi4, mesure 3
    ];
    let xml = render(&notes, 120.0, 4);
    let blocks = note_blocks(&xml);
    assert_eq!(
        blocks.len(),
        34,
        "note + silences de chaque case des mesures"
    );
    assert_eq!(count(&xml, "<pitch>"), 4);
    assert_eq!(
        count(&xml, "<chord/>"),
        1,
        "une seule seconde note d'accord"
    );
    assert_eq!(
        count(&xml, "<duration>1</duration>"),
        33,
        "4 notes et 29 silences d'une case"
    );
    assert_eq!(count(&xml, "<rest/>"), 29, "mesure 1 : 14, mesure 3 : 15");
    assert_eq!(count(&xml, "<measure number="), 3);
    assert_eq!(
        count(&xml, "<rest measure=\"yes\"/>"),
        1,
        "mesure 2 vide : un silence de mesure"
    );
    assert_eq!(count(&xml, "<duration>16</duration>"), 1);
    let second = xml
        .split("<measure number=\"2\">")
        .nth(1)
        .and_then(|block| block.split("</measure>").next())
        .expect("mesure 2 présente");
    assert!(
        second.contains("<rest measure=\"yes\"/>"),
        "la mesure 2 vide ne contient qu'un silence de mesure"
    );
    assert_eq!(count(second, "<pitch>"), 0);

    // La note la plus grave ouvre l'accord, la suivante porte <chord/>.
    assert!(blocks[0].contains("<step>E</step>"));
    assert!(!blocks[0].contains("<chord/>"));
    assert!(blocks[1].contains("<chord/>"));
    assert!(blocks[1].contains("<step>B</step>"));
    // Les hauteurs suivent les TabNote : Mi2, Si2, Fa3, Mi4.
    assert!(blocks[0].contains("<octave>2</octave>"));
    let fa3 = blocks
        .iter()
        .find(|block| block.contains("<step>F</step>"))
        .expect("Fa3 présent");
    assert!(fa3.contains("<octave>3</octave>"), "Fa3 = MIDI 53");
    assert!(!fa3.contains("<chord/>"));
}

#[test]
fn empty_score_is_a_single_silent_measure() {
    let xml = render(&[], 120.0, 4);
    assert_eq!(count(&xml, "<measure number="), 1);
    assert_eq!(count(&xml, "<note>"), 1);
    assert_eq!(count(&xml, "<rest measure=\"yes\"/>"), 1);
    assert_eq!(count(&xml, "<duration>16</duration>"), 1);
    assert_eq!(count(&xml, "<pitch>"), 0);
    assert_eq!(count(&xml, "<chord/>"), 0);
    assert!(xml.contains("<per-minute>120</per-minute>"));
    assert!(xml.contains("<clef-octave-change>-1</clef-octave-change>"));
    assert_eq!(count(&xml, "<staff-details>"), 0, "pas de tablature ici");
}

#[test]
fn title_is_escaped_and_optional() {
    let xml = to_musicxml(
        &[],
        &Grid::uniform(0.125),
        &STANDARD_TUNING,
        "Rock & Roll <live>",
        120.0,
        4,
    );
    assert!(xml.contains("<movement-title>Rock &amp; Roll &lt;live&gt;</movement-title>"));
    let untitled = to_musicxml(&[], &Grid::uniform(0.125), &STANDARD_TUNING, "", 120.0, 4);
    assert!(!untitled.contains("<movement-title>"));
}

#[test]
fn tempo_is_formatted_and_guarded() {
    assert!(render(&[], 96.5, 4).contains("<per-minute>96.5</per-minute>"));
    assert!(render(&[], 120.01, 4).contains("<per-minute>120</per-minute>"));
    assert!(render(&[], 0.0, 4).contains("<per-minute>120</per-minute>"));
    assert!(render(&[], f64::NAN, 4).contains("<per-minute>120</per-minute>"));
    assert!(render(&[], 132.0, 4).contains("<sound tempo=\"132\"/>"));
}

#[test]
fn meter_drives_measure_length() {
    let notes = [note(11, 2, 0), note(12, 2, 0)];
    let xml = render(&notes, 120.0, 3);
    assert!(xml.contains("<beats>3</beats>"));
    assert!(xml.contains("<beat-type>4</beat-type>"));
    assert_eq!(
        count(&xml, "<measure number="),
        2,
        "case 12 = début de la mesure 2"
    );
    assert_eq!(count(&xml, "<rest/>"), 22, "11 silences par mesure de 3/4");
    assert_eq!(count(&xml, "<pitch>"), 2);
}

#[test]
fn negative_cells_are_clamped_to_the_first_measure() {
    let xml = render(&[note(-3, 0, 0)], 120.0, 4);
    assert_eq!(count(&xml, "<measure number="), 1);
    assert_eq!(count(&xml, "<pitch>"), 1);
    let first = note_blocks(&xml)[0];
    assert!(first.contains("<pitch>"), "la case négative tombe case 0");
}

#[test]
fn sharps_use_alter() {
    // Ré#3 : corde de ré (50) + case 1.
    let xml = render(&[note(0, 2, 1)], 120.0, 4);
    assert!(xml.contains("<step>D</step>"));
    assert!(xml.contains("<alter>1</alter>"));
    assert!(xml.contains("<octave>3</octave>"));
}

#[test]
fn scordatura_keeps_part_name_and_program() {
    let tuning: Tuning = [38, 45, 50, 57, 62, 65];
    let xml = to_musicxml(
        &[note(0, 0, 0)],
        &Grid::uniform(0.125),
        &tuning,
        "Koyunbaba",
        120.0,
        4,
    );
    assert!(xml.contains("<part-name>Guitar</part-name>"));
    assert!(xml.contains("<midi-program>24</midi-program>"));
    assert!(xml.contains("<instrument-name>Guitare (scordatura D A D A D F)</instrument-name>"));
}

#[test]
fn standard_tuning_keeps_plain_instrument_name() {
    let xml = render(&[note(0, 0, 0)], 120.0, 4);
    assert!(xml.contains("<instrument-name>Guitar</instrument-name>"));
    assert!(!xml.contains("scordatura"));
}

/// La partition reste en notation standard : clé de sol 8vb, rien de tablature.
#[test]
fn standard_layout_is_g_clef_without_technical() {
    let notes = [note(0, 0, 3), note(0, 1, 2), note(4, 5, 1)];
    let xml = render(&notes, 120.0, 4);
    assert!(xml.contains("<sign>G</sign>"));
    assert!(xml.contains("<line>2</line>"));
    assert!(xml.contains("<clef-octave-change>-1</clef-octave-change>"));
    assert!(!xml.contains("<sign>TAB</sign>"));
    assert!(!xml.contains("<staff-details>"), "pas de staff-details");
    assert!(!xml.contains("<staff-tuning"), "pas d'accordage");
    assert!(!xml.contains("<technical>"), "pas de corde ni de frette");
    assert!(!xml.contains("<fret>"));
    assert!(!xml.contains("<string>"));
    // Le contenu musical reste complet.
    assert_eq!(count(&xml, "<pitch>"), 3);
    assert_eq!(count(&xml, "<chord/>"), 1);
    assert_eq!(count(&xml, "<measure number="), 1);
}

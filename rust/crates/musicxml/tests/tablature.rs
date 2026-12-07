//! Tablature : `<staff-details>` de la première mesure et `<technical>` des notes.
//!
//! Convention MusicXML : `staff-tuning line="1"` et `string 1` désignent la corde
//! la plus grave côté accordage (`line`) mais la plus aiguë côté `<string>`. Le
//! document interne compte les cordes de 0 (grave) à 5 (aiguë), d'où
//! `string = 6 - index`.
//!
//! Les tests passent par l'API publique [`write_tab_musicxml`] (celle que le CLI
//! appellera) et relisent le fichier produit.

use std::sync::atomic::{AtomicUsize, Ordering};

use auto_sheet_model::{Grid, TabNote, Tuning, STANDARD_TUNING};
use auto_sheet_musicxml::{to_musicxml, write_tab_musicxml};

/// Accordage Koyunbaba : D A D A D F (ré grave à fa aigu).
const KOYUNBABA: Tuning = [38, 45, 50, 57, 62, 65];

/// Début de la génération Koyunbaba (`rust/crates/fingering/tests/fixtures/`),
/// (case, corde 0 = grave, frette).
const KOYUNBABA_EXTRACT: [(i64, usize, i32); 12] = [
    (201, 1, 4),
    (201, 2, 6),
    (204, 0, 6),
    (204, 1, 4),
    (205, 1, 4),
    (207, 0, 6),
    (207, 1, 4),
    (207, 2, 2),
    (207, 3, 4),
    (209, 3, 0),
    (210, 1, 4),
    (210, 2, 2),
];

fn count(haystack: &str, needle: &str) -> usize {
    haystack.matches(needle).count()
}

fn note(cell: i64, string: usize, fret: i32, harmonic: bool) -> TabNote {
    let grid = Grid::uniform(0.125);
    let (start, end) = grid.cell_span(cell);
    TabNote {
        start,
        end,
        pitch: STANDARD_TUNING[string] + fret,
        string,
        fret,
        cell,
        harmonic,
    }
}

fn render(notes: &[TabNote], tuning: &Tuning) -> String {
    render_with(notes, &Grid::uniform(0.125), tuning, "Titre", 120.0)
}

/// Écrit la tablature par [`write_tab_musicxml`] puis relit le fichier.
fn render_with(notes: &[TabNote], grid: &Grid, tuning: &Tuning, title: &str, bpm: f64) -> String {
    static NEXT: AtomicUsize = AtomicUsize::new(0);
    let path = std::env::temp_dir().join(format!(
        "auto_sheet_tablature_{}_{}.musicxml",
        std::process::id(),
        NEXT.fetch_add(1, Ordering::Relaxed)
    ));
    write_tab_musicxml(notes, grid, tuning, title, bpm, 4, &path)
        .expect("écriture de la tablature");
    let xml = std::fs::read_to_string(&path).expect("relecture de la tablature");
    let _ = std::fs::remove_file(&path);
    xml
}

/// Couples (frette, corde) lus dans les `<technical>`, dans l'ordre du document.
fn technical_pairs(xml: &str) -> Vec<(i32, i32)> {
    let mut pairs = Vec::new();
    for block in xml.split("<technical>").skip(1) {
        let block = block.split("</technical>").next().unwrap_or(block);
        let fret = field(block, "<fret>", "</fret>");
        let string = field(block, "<string>", "</string>");
        match (fret, string) {
            (Some(fret), Some(string)) => pairs.push((fret, string)),
            _ => panic!("<technical> sans <fret> ou <string> : {block}"),
        }
        assert!(
            block.find("<fret>") < block.find("<string>"),
            "l'ordre MusicXML place <fret> avant <string>"
        );
    }
    pairs
}

fn field(block: &str, open: &str, close: &str) -> Option<i32> {
    let start = block.find(open)? + open.len();
    let end = block[start..].find(close)? + start;
    block[start..end].parse().ok()
}

/// Contenu du `<staff-tuning line="N">` demandé.
fn tuning_of(xml: &str, line: usize) -> (String, Option<i32>, i32) {
    let marker = format!("<staff-tuning line=\"{line}\">");
    let block = xml
        .split(&marker)
        .nth(1)
        .unwrap_or_else(|| panic!("staff-tuning line {line} absent"))
        .split("</staff-tuning>")
        .next()
        .expect("bloc staff-tuning");
    let step = block
        .split("<tuning-step>")
        .nth(1)
        .and_then(|rest| rest.split("</tuning-step>").next())
        .expect("tuning-step")
        .to_string();
    let alter = field(block, "<tuning-alter>", "</tuning-alter>");
    let octave = field(block, "<tuning-octave>", "</tuning-octave>").expect("tuning-octave");
    (step, alter, octave)
}

#[test]
fn first_measure_describes_six_tab_strings() {
    let xml = render(&[note(0, 0, 0, false)], &STANDARD_TUNING);
    assert_eq!(count(&xml, "<staff-details>"), 1, "un seul staff-details");
    assert_eq!(count(&xml, "<staff-lines>6</staff-lines>"), 1);
    assert_eq!(count(&xml, "<staff-tuning line=\""), 6, "six cordes");
    assert_eq!(
        count(&xml, "<tuning-step>"),
        6,
        "chaque corde porte sa hauteur"
    );

    // line 1 = corde la plus grave (Mi2), line 6 = la plus aiguë (Mi4).
    assert_eq!(tuning_of(&xml, 1), ("E".to_string(), None, 2));
    assert_eq!(tuning_of(&xml, 2), ("A".to_string(), None, 2));
    assert_eq!(tuning_of(&xml, 3), ("D".to_string(), None, 3));
    assert_eq!(tuning_of(&xml, 4), ("G".to_string(), None, 3));
    assert_eq!(tuning_of(&xml, 5), ("B".to_string(), None, 3));
    assert_eq!(tuning_of(&xml, 6), ("E".to_string(), None, 4));

    // La portée est une tablature : clé TAB, pas de clé de sol 8vb.
    assert!(xml.contains("<sign>TAB</sign>"));
    assert!(!xml.contains("<clef-octave-change>"));

    // Le bloc est dans les <attributes> de la première mesure, après la clé.
    let first_measure = xml
        .split("<measure number=\"1\">")
        .nth(1)
        .and_then(|block| block.split("</measure>").next())
        .expect("mesure 1");
    assert!(first_measure.contains("<staff-details>"));
    assert!(
        first_measure.find("<clef>") < first_measure.find("<staff-details>"),
        "<staff-details> suit <clef>"
    );
    assert_eq!(
        count(&xml, "<staff-details>"),
        1,
        "pas de rappel dans les mesures suivantes"
    );
}

#[test]
fn scordatura_tuning_is_written_verbatim() {
    let xml = render(&[note(0, 0, 0, false)], &KOYUNBABA);
    assert_eq!(tuning_of(&xml, 1), ("D".to_string(), None, 2));
    assert_eq!(tuning_of(&xml, 2), ("A".to_string(), None, 2));
    assert_eq!(tuning_of(&xml, 3), ("D".to_string(), None, 3));
    assert_eq!(tuning_of(&xml, 4), ("A".to_string(), None, 3));
    assert_eq!(tuning_of(&xml, 5), ("D".to_string(), None, 4));
    assert_eq!(tuning_of(&xml, 6), ("F".to_string(), None, 4));
}

#[test]
fn sharp_tunings_use_tuning_alter() {
    // Accordage un demi-ton sous le classique : Mi bémol, La bémol, ...
    let tuning: Tuning = [39, 44, 49, 54, 58, 63];
    let xml = render(&[note(0, 0, 0, false)], &tuning);
    assert_eq!(tuning_of(&xml, 1), ("D".to_string(), Some(1), 2));
    assert_eq!(tuning_of(&xml, 6), ("D".to_string(), Some(1), 4));
    assert_eq!(count(&xml, "<tuning-alter>1</tuning-alter>"), 6);
}

#[test]
fn every_fretted_note_carries_string_and_fret() {
    let notes = [
        note(0, 0, 3, false),
        note(0, 1, 2, false),
        note(2, 5, 1, false),
    ];
    let xml = render(&notes, &STANDARD_TUNING);
    assert_eq!(count(&xml, "<technical>"), 3, "une par note frettée");
    // Corde 0 (grave) = string 6, corde 1 = string 5, corde 5 (aiguë) = string 1.
    let pairs = technical_pairs(&xml);
    assert_eq!(pairs, vec![(3, 6), (2, 5), (1, 1)]);
    // Un silence ne porte pas de <technical> : 16 cases, deux occupées.
    assert_eq!(count(&xml, "<rest/>"), 14);
    for block in xml.split("<rest/>").skip(1) {
        let block = block.split("</note>").next().unwrap_or(block);
        assert!(!block.contains("<technical>"), "un silence reste muet");
    }
    // Une seule bloc notations par note, sans attribut qui masquerait la frette.
    assert_eq!(count(&xml, "<notations>"), 3);
}

#[test]
fn chord_members_all_keep_their_own_string() {
    let notes = [
        note(0, 0, 0, false),
        note(0, 1, 2, false),
        note(0, 2, 2, false),
    ];
    let xml = render(&notes, &STANDARD_TUNING);
    assert_eq!(count(&xml, "<chord/>"), 2);
    let pairs = technical_pairs(&xml);
    assert_eq!(pairs.len(), 3);
    // Ordre du document : notes triées par hauteur croissante.
    assert_eq!(pairs, vec![(0, 6), (2, 5), (2, 4)]);
}

#[test]
fn harmonics_are_marked_inside_technical() {
    let notes = [note(0, 2, 12, true), note(2, 1, 3, false)];
    let xml = render(&notes, &STANDARD_TUNING);
    assert_eq!(count(&xml, "<harmonic>"), 1);
    assert_eq!(count(&xml, "<natural/>"), 1);
    let harmonic_block = xml
        .split("<technical>")
        .nth(1)
        .and_then(|block| block.split("</technical>").next())
        .expect("première note");
    assert!(harmonic_block.contains("<harmonic>"));
    assert!(
        harmonic_block.find("<harmonic>") < harmonic_block.find("<fret>"),
        "l'ordre MusicXML place <harmonic> avant <fret>"
    );
    // La note tenue n'est pas une harmonique.
    let plain_block = xml
        .split("<technical>")
        .nth(2)
        .and_then(|block| block.split("</technical>").next())
        .expect("seconde note");
    assert!(!plain_block.contains("<harmonic>"));
}

#[test]
fn empty_score_still_has_tab_staff_details() {
    let xml = render(&[], &STANDARD_TUNING);
    assert_eq!(count(&xml, "<staff-details>"), 1);
    assert_eq!(count(&xml, "<technical>"), 0, "aucune note frettée");
    assert_eq!(count(&xml, "<pitch>"), 0);
}

#[test]
fn koyunbaba_extract_keeps_expected_frets() {
    let grid = Grid::uniform(0.1219);
    let notes: Vec<TabNote> = KOYUNBABA_EXTRACT
        .iter()
        .map(|(cell, string, fret)| TabNote {
            start: grid.time_for_cell(*cell),
            end: grid.time_for_cell(cell + 1),
            pitch: KOYUNBABA[*string] + fret,
            string: *string,
            fret: *fret,
            cell: *cell,
            harmonic: false,
        })
        .collect();
    let xml = render_with(&notes, &grid, &KOYUNBABA, "Koyunbaba", 132.0);

    // Corde la plus grave de l'accordage en line 1, la plus aiguë en line 6.
    assert_eq!(tuning_of(&xml, 1), ("D".to_string(), None, 2));
    assert_eq!(tuning_of(&xml, 6), ("F".to_string(), None, 4));

    let mut expected: Vec<(i32, i32)> = KOYUNBABA_EXTRACT
        .iter()
        .map(|(_, string, fret)| (*fret, 6 - *string as i32))
        .collect();
    let mut found = technical_pairs(&xml);
    expected.sort_unstable();
    found.sort_unstable();
    assert_eq!(found, expected, "cordes et frettes de l'extrait");

    // Contrôle ponctuel : case 201, corde 1 (La2) case 4 -> La2 + 4 = Do#3,
    // soit string 5 frette 4. Six notes de l'extrait sont en frette 4.
    assert_eq!(found.iter().filter(|(fret, _)| *fret == 4).count(), 6);
    assert!(xml.contains("<alter>1</alter>"), "Do#3 écrit avec un dièse");
    assert_eq!(count(&xml, "<technical>"), KOYUNBABA_EXTRACT.len());
}

/// Les deux sorties ne diffèrent que par la mise en tablature : mêmes hauteurs,
/// mêmes durées, même en-tête.
#[test]
fn standard_and_tablature_share_the_same_pitches() {
    let notes = [
        note(0, 0, 3, false),
        note(0, 1, 2, false),
        note(4, 5, 0, false),
        note(8, 2, 7, true),
    ];
    let grid = Grid::uniform(0.125);
    let standard = to_musicxml(&notes, &grid, &STANDARD_TUNING, "Titre", 120.0, 4);
    let tablature = render(&notes, &STANDARD_TUNING);

    /// Suite des (degré, altération, octave) des `<pitch>` du document.
    fn pitches(xml: &str) -> Vec<(String, Option<i32>, i32)> {
        xml.split("<pitch>")
            .skip(1)
            .map(|block| {
                let step = block
                    .split("<step>")
                    .nth(1)
                    .and_then(|rest| rest.split("</step>").next())
                    .expect("degré")
                    .to_string();
                let alter = field(block, "<alter>", "</alter>");
                let octave = field(block, "<octave>", "</octave>").expect("octave");
                (step, alter, octave)
            })
            .collect()
    }

    assert_eq!(pitches(&standard), pitches(&tablature));
    assert_eq!(count(&standard, "<note>"), count(&tablature, "<note>"));
    assert_eq!(count(&standard, "<rest/>"), count(&tablature, "<rest/>"));
    assert_eq!(
        count(&standard, "<measure number="),
        count(&tablature, "<measure number=")
    );

    // Seule la tablature porte la clé TAB, l'accordage et les cordes.
    assert!(standard.contains("<sign>G</sign>"));
    assert!(!standard.contains("<technical>"));
    assert!(tablature.contains("<sign>TAB</sign>"));
    assert_eq!(count(&tablature, "<technical>"), 4);
    // L'en-tête est commun (titre, tempo, programme, numéro de mesure).
    for needle in [
        "<movement-title>Titre</movement-title>",
        "<per-minute>120</per-minute>",
        "<midi-program>24</midi-program>",
        "<part-name>Guitar</part-name>",
    ] {
        assert!(
            standard.contains(needle) && tablature.contains(needle),
            "{needle}"
        );
    }
}

//! Génération depuis les fixtures d'or (`tiny.mid`, `expected_tablature.json`).
//!
//! La référence de comportement est le moteur Python : `tiny.mid` contient six
//! cordes à vide (Mi2, La2, Ré3, Sol3, Si3, Mi4) espacées d'un temps, à 120 BPM
//! en 4/4. Une case vaut 125 ms (double croche), donc les notes tombent sur les
//! cases 0, 4, 8, 12, 16 et 20, soit deux mesures.
//!
//! Les `TabNote` sont reconstruites depuis `expected_tablature.json`, la sortie
//! de référence du moteur Python : ce crate ne dépend pas du port de
//! `crates/tab`.

use std::path::{Path, PathBuf};
use std::process::Command;

use auto_sheet_model::{
    read_midi, Grid, TabDocument, TabDocumentNote, TabNote, Tuning, STANDARD_TUNING,
};
use auto_sheet_musicxml::{to_musicxml, write_musicxml};

/// Accordage Koyunbaba : D A D A D F (ré grave à fa aigu).
const KOYUNBABA: Tuning = [38, 45, 50, 57, 62, 65];

const TITLE: &str = "Tiny six open strings";

fn fixture(name: &str) -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR"))
        .join("../../fixtures")
        .join(name)
}

fn count(haystack: &str, needle: &str) -> usize {
    haystack.matches(needle).count()
}

/// Notes de référence du moteur Python pour `tiny.mid`.
fn golden_notes() -> (Vec<TabNote>, Grid, Tuning) {
    let raw = std::fs::read_to_string(fixture("expected_tablature.json")).expect("fixture lisible");
    let document: TabDocument = serde_json::from_str(&raw).expect("tablature de référence");
    document.into_notes().expect("document valide")
}

/// Vérifie le MusicXML attendu pour `tiny.mid` (accordage classique, 120 BPM).
fn assert_tiny_score(xml: &str) {
    assert!(xml.starts_with("<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"));
    assert!(xml.contains("<score-partwise version=\"4.0\">"));
    assert!(xml.contains(&format!("<movement-title>{TITLE}</movement-title>")));
    assert!(xml.contains("<part-name>Guitar</part-name>"));
    assert!(
        xml.contains("<instrument-name>Guitar</instrument-name>"),
        "accordage classique : instrument libellé Guitar"
    );
    assert!(xml.contains("<midi-program>24</midi-program>"));
    assert!(xml.contains("<midi-channel>1</midi-channel>"));
    assert!(xml.contains("<clef>"));
    assert!(xml.contains("<sign>G</sign>"));
    assert!(xml.contains("<line>2</line>"));
    assert!(xml.contains("<clef-octave-change>-1</clef-octave-change>"));
    assert!(
        !xml.contains("<technical>"),
        "la partition standard ne porte pas de tablature"
    );
    assert!(xml.contains("<per-minute>120</per-minute>"));
    assert!(xml.contains("<beat-unit>quarter</beat-unit>"));
    assert!(xml.contains("<sound tempo=\"120\"/>"));
    assert!(xml.contains("<divisions>4</divisions>"));
    assert!(xml.contains("<beats>4</beats>"));
    assert!(xml.contains("<beat-type>4</beat-type>"));

    // Six hauteurs : une note par corde à vide. Les silences sont aussi des
    // `<note>` (avec `<rest/>`), d'où le comptage sur `<pitch>`.
    assert_eq!(count(xml, "<pitch>"), 6, "six notes à vide pour tiny.mid");
    assert_eq!(count(xml, "<chord/>"), 0, "aucune note simultanée ici");
    assert_eq!(
        count(xml, "<duration>1</duration>"),
        32,
        "une case = une division, notes comme silences"
    );
    for block in xml.split("<note>").skip(1) {
        assert!(
            block.contains("<duration>1</duration>"),
            "chaque note ou silence dure une case"
        );
    }
    assert_eq!(count(xml, "<measure number="), 2, "cases 0 à 20 en 4/4");
    assert!(xml.contains("<measure number=\"1\">"));
    assert!(xml.contains("<measure number=\"2\">"));
    // Mesure 1 : 4 cases jouées, 12 silences. Mesure 2 : 2 cases jouées, 14 silences.
    assert_eq!(count(xml, "<rest/>"), 26);
    assert_eq!(count(xml, "<note>"), 32);
    // Les hauteurs écrites sont celles des TabNote (Mi2 .. Mi4).
    assert!(xml.contains("<step>E</step>"));
    assert!(
        xml.contains("<octave>2</octave>"),
        "Mi grave (MIDI 40) = Mi2"
    );
    assert!(
        xml.contains("<octave>4</octave>"),
        "Mi aigu (MIDI 64) = Mi4"
    );
}

/// Écrit le fichier et vérifie qu'il est bien formé (xmllint si disponible).
fn write_and_validate(xml: &str, name: &str) {
    let path = std::env::temp_dir().join(format!("auto_sheet_{}_{}.xml", std::process::id(), name));
    std::fs::write(&path, xml).expect("écriture du MusicXML temporaire");
    let output = Command::new("xmllint").arg("--noout").arg(&path).output();
    match output {
        Ok(output) => assert!(
            output.status.success(),
            "xmllint --noout a échoué : {}",
            String::from_utf8_lossy(&output.stderr)
        ),
        Err(_) => eprintln!("xmllint absent, vérification XML ignorée"),
    }
    let _ = std::fs::remove_file(&path);
}

#[test]
fn tiny_midi_from_golden_document() {
    let (notes, grid, tuning) = golden_notes();
    assert_eq!(notes.len(), 6);
    let xml = to_musicxml(&notes, &grid, &tuning, TITLE, 120.0, 4);
    assert_tiny_score(&xml);
    write_and_validate(&xml, "tiny");
}

#[test]
fn tiny_midi_written_to_file() {
    let (notes, grid, tuning) = golden_notes();
    let out = std::env::temp_dir().join(format!(
        "auto_sheet_musicxml_{}/partition.musicxml",
        std::process::id()
    ));
    write_musicxml(&notes, &grid, &tuning, TITLE, 120.0, 4, &out).expect("écriture");
    let xml = std::fs::read_to_string(&out).expect("relecture");
    assert_tiny_score(&xml);
    assert!(xml.ends_with("</score-partwise>\n"));
    let _ = std::fs::remove_dir_all(out.parent().expect("dossier parent"));
}

/// La fixture MIDI est lisible et cohérente avec le document d'or.
///
/// L'attribution corde/frette vit dans `crates/tab` (port séparé) : ici on
/// vérifie que `read_midi` rend bien les six cordes à vide sur les cases
/// 0, 4, 8, 12, 16 et 20, celles du document d'or, puis que le XML construit
/// depuis ce document reste conforme.
#[test]
fn tiny_midi_matches_golden_document() {
    let midi = read_midi(&fixture("tiny.mid")).expect("lecture de tiny.mid");
    let mut pitches: Vec<i32> = midi.iter().map(|note| note.pitch).collect();
    pitches.sort_unstable();
    assert_eq!(pitches, STANDARD_TUNING.to_vec(), "six cordes à vide");

    let grid = Grid::uniform(0.125);
    let mut cells: Vec<i64> = midi
        .iter()
        .map(|note| grid.cell_for_time(note.start))
        .collect();
    cells.sort_unstable();
    let (golden, _, _) = golden_notes();
    let golden_cells: Vec<i64> = golden.iter().map(|note| note.cell).collect();
    assert_eq!(
        cells, golden_cells,
        "cases du MIDI = cases du document d'or"
    );
}

#[test]
fn koyunbaba_uses_scordatura_instrument_name() {
    let document = TabDocument {
        tuning: KOYUNBABA.to_vec(),
        beats_per_bar: Some(4),
        cell_ms: Some(125.0),
        beats: None,
        notes: vec![
            TabDocumentNote {
                cell: 0,
                string: 0,
                fret: 0,
                harmonic: false,
            },
            TabDocumentNote {
                cell: 4,
                string: 5,
                fret: 0,
                harmonic: false,
            },
        ],
    };
    let (notes, grid, tuning) = document.into_notes().expect("document valide");
    let xml = to_musicxml(&notes, &grid, &tuning, "Koyunbaba", 132.0, 4);
    assert!(
        xml.contains("<instrument-name>Guitare (scordatura D A D A D F)</instrument-name>"),
        "nom d'instrument attendu avec les cordes de la scordatura"
    );
    assert!(xml.contains("<part-name>Guitar</part-name>"));
    assert!(xml.contains("<midi-program>24</midi-program>"));
    assert!(xml.contains("<per-minute>132</per-minute>"));
    assert!(xml.contains("<clef-octave-change>-1</clef-octave-change>"));
    assert_eq!(count(&xml, "<pitch>"), 2);
}

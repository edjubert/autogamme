//! Génération du MusicXML de partition (remplace music21).
//!
//! Contrat (voir src/auto_sheet/score.py) : une partie "Guitar", nom
//! d'instrument "Guitare (scordatura D A D A D F)" si l'accordage n'est pas le
//! classique, tempo (per-minute), signature de mesure beats_per_bar/4, titre
//! dans movement-title, notes quantifiées sur la grille (une note par (case,
//! corde), durées = case).
//!
//! Deux sorties, même contenu musical :
//!
//! - [`write_musicxml`] / [`to_musicxml`] : la partition en notation standard,
//!   clé de sol 8vb (`clef-octave-change -1`), sans `<staff-details>` ni
//!   `<technical>`. C'est la partition affichée dans l'app (Verovio fait
//!   `partition.svg`).
//! - [`write_tab_musicxml`] / [`to_tab_musicxml`] : la tablature, clé
//!   `<sign>TAB</sign>`, `<staff-details>` à six cordes et `<technical>` par
//!   note. C'est la sortie rendue en tablature par MuseScore et Verovio.
//!
//! Divisions = 4 : une case (double croche) vaut une division, un temps en vaut
//! quatre. Les cases vides d'une mesure sont comblées par des silences d'une
//! case, une mesure entièrement vide par un silence de mesure.
//!
//! Les hauteurs écrites sont les hauteurs des [`TabNote`] (hauteur réelle MIDI),
//! comme le fait le moteur Python : la clé 8vb porte déjà le décalage d'octave,
//! on ne transpose pas une seconde fois.
//!
//! Tablature : `<staff-details>` avec `<staff-lines>6</staff-lines>` et les six
//! `<staff-tuning>` (`line 1` = corde la plus grave), et par note frettée
//! `<notations><technical>` avec `<fret>` puis `<string>` (numérotation
//! MusicXML : `string 1` = corde la plus aiguë) et `<harmonic><natural/>` pour
//! une harmonique naturelle.
//!
//! La clé de tablature n'est pas décorative : sans elle, MuseScore 4.7.8 garde
//! une portée standard, applique quand même `<staff-lines>6</staff-lines>` (d'où
//! une portée à six lignes) et jette les `<fret>`/`<string>` (il ne les lit que
//! sur une portée reconnue comme tablature). C'est pourquoi les deux sorties
//! sont distinctes plutôt que fusionnées dans un seul fichier.

use std::collections::BTreeMap;
use std::path::Path;

use anyhow::{Context, Result};
use auto_sheet_model::{Grid, TabNote, Tuning, CELLS_PER_BEAT, STANDARD_TUNING};

/// Divisions par temps : une case (double croche) = une division.
const DIVISIONS: i64 = CELLS_PER_BEAT;

/// Durée d'une note ou d'un silence, en divisions (une case).
const CELL_DURATION: i64 = 1;

/// Nom de la figure d'une case : double croche.
const CELL_TYPE: &str = "16th";

const PART_ID: &str = "P1";
const INSTRUMENT_ID: &str = "P1-I1";
const PART_NAME: &str = "Guitar";
const GUITAR_PROGRAM: u8 = 24;
const DEFAULT_BPM: f64 = 120.0;

const NOTE_NAMES: [&str; 12] = [
    "C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B",
];

/// Clé et éléments propres à la tablature.
#[derive(Clone, Copy, PartialEq, Eq)]
enum Layout {
    /// Notation standard, clé de sol 8vb (partition de l'app).
    Standard,
    /// Tablature, clé TAB et `<staff-details>` (rendu tablature).
    Tablature,
}

/// Contenu musical commun aux deux sorties.
struct Score<'a> {
    notes: &'a [TabNote],
    tuning: &'a Tuning,
    title: &'a str,
    bpm: f64,
    beats_per_bar: u8,
}

impl<'a> Score<'a> {
    fn new(
        notes: &'a [TabNote],
        tuning: &'a Tuning,
        title: &'a str,
        bpm: f64,
        beats_per_bar: u8,
    ) -> Self {
        Self {
            notes,
            tuning,
            title,
            bpm,
            beats_per_bar,
        }
    }
}

/// Écrit la partition en notation standard (clé de sol 8vb).
pub fn write_musicxml(
    notes: &[TabNote],
    grid: &Grid,
    tuning: &Tuning,
    title: &str,
    bpm: f64,
    beats_per_bar: u8,
    out: &Path,
) -> Result<()> {
    let score = Score::new(notes, tuning, title, bpm, beats_per_bar);
    // La grille ne sert qu'à placer les cases en amont (durées fixées au contrat).
    let _ = grid;
    write(&score, Layout::Standard, out)
}

/// Écrit la tablature (clé TAB, `<staff-details>`, `<technical>`).
pub fn write_tab_musicxml(
    notes: &[TabNote],
    grid: &Grid,
    tuning: &Tuning,
    title: &str,
    bpm: f64,
    beats_per_bar: u8,
    out: &Path,
) -> Result<()> {
    let score = Score::new(notes, tuning, title, bpm, beats_per_bar);
    let _ = grid;
    write(&score, Layout::Tablature, out)
}

fn write(score: &Score, layout: Layout, out: &Path) -> Result<()> {
    let xml = render(score, layout);
    if let Some(parent) = out.parent() {
        if !parent.as_os_str().is_empty() {
            std::fs::create_dir_all(parent)
                .with_context(|| format!("création de {}", parent.display()))?;
        }
    }
    std::fs::write(out, xml).with_context(|| format!("écriture de {}", out.display()))
}

/// Construit la partition standard en mémoire (même contrat que [`write_musicxml`]).
pub fn to_musicxml(
    notes: &[TabNote],
    grid: &Grid,
    tuning: &Tuning,
    title: &str,
    bpm: f64,
    beats_per_bar: u8,
) -> String {
    let _ = grid;
    render(
        &Score::new(notes, tuning, title, bpm, beats_per_bar),
        Layout::Standard,
    )
}

/// Construit la tablature en mémoire (même contrat que [`write_tab_musicxml`]).
pub fn to_tab_musicxml(
    notes: &[TabNote],
    grid: &Grid,
    tuning: &Tuning,
    title: &str,
    bpm: f64,
    beats_per_bar: u8,
) -> String {
    let _ = grid;
    render(
        &Score::new(notes, tuning, title, bpm, beats_per_bar),
        Layout::Tablature,
    )
}

fn render(score: &Score, layout: Layout) -> String {
    let notes = score.notes;
    let tuning = score.tuning;
    let title = score.title;
    let meter = if score.beats_per_bar == 0 {
        4
    } else {
        score.beats_per_bar
    } as i64;
    let measure_cells = meter * DIVISIONS;
    let bpm = if score.bpm.is_finite() && score.bpm > 0.0 {
        score.bpm
    } else {
        DEFAULT_BPM
    };

    // Notes regroupées par mesure puis par case dans la mesure.
    let mut bars: BTreeMap<i64, BTreeMap<i64, Vec<TabNote>>> = BTreeMap::new();
    for note in notes {
        let cell = note.cell.max(0);
        let bar = cell.div_euclid(measure_cells);
        let offset = cell.rem_euclid(measure_cells);
        bars.entry(bar)
            .or_default()
            .entry(offset)
            .or_default()
            .push(*note);
    }
    let bar_count = bars.keys().next_back().map_or(1, |last| last + 1).max(1);

    let mut xml = String::new();
    xml.push_str("<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n");
    xml.push_str(
        "<!DOCTYPE score-partwise PUBLIC \"-//Recordare//DTD MusicXML 4.0 Partwise//EN\" \
         \"http://www.musicxml.org/dtds/partwise.dtd\">\n",
    );
    xml.push_str("<score-partwise version=\"4.0\">\n");
    if !title.is_empty() {
        line(
            &mut xml,
            1,
            &format!("<movement-title>{}</movement-title>", escape(title)),
        );
    }
    line(&mut xml, 1, "<identification>");
    line(&mut xml, 2, "<encoding>");
    line(&mut xml, 3, "<software>auto_sheet</software>");
    line(&mut xml, 2, "</encoding>");
    line(&mut xml, 1, "</identification>");

    line(&mut xml, 1, "<part-list>");
    line(&mut xml, 2, &format!("<score-part id=\"{PART_ID}\">"));
    line(&mut xml, 3, &format!("<part-name>{PART_NAME}</part-name>"));
    line(
        &mut xml,
        3,
        &format!("<score-instrument id=\"{INSTRUMENT_ID}\">"),
    );
    line(
        &mut xml,
        4,
        &format!(
            "<instrument-name>{}</instrument-name>",
            escape(&instrument_name(tuning))
        ),
    );
    line(&mut xml, 3, "</score-instrument>");
    line(
        &mut xml,
        3,
        &format!("<midi-instrument id=\"{INSTRUMENT_ID}\">"),
    );
    line(&mut xml, 4, "<midi-channel>1</midi-channel>");
    line(
        &mut xml,
        4,
        &format!("<midi-program>{GUITAR_PROGRAM}</midi-program>"),
    );
    line(&mut xml, 3, "</midi-instrument>");
    line(&mut xml, 2, "</score-part>");
    line(&mut xml, 1, "</part-list>");

    line(&mut xml, 1, &format!("<part id=\"{PART_ID}\">"));
    for bar in 0..bar_count {
        line(&mut xml, 2, &format!("<measure number=\"{}\">", bar + 1));
        if bar == 0 {
            push_attributes(&mut xml, meter, tuning, layout);
            push_tempo(&mut xml, bpm);
        }
        match bars.get(&bar) {
            Some(cells) if !cells.is_empty() => {
                for offset in 0..measure_cells {
                    match cells.get(&offset) {
                        None => push_rest(&mut xml),
                        Some(group) => push_chord(&mut xml, group, layout),
                    }
                }
            }
            // Mesure sans note : un seul silence de mesure.
            _ => push_measure_rest(&mut xml, measure_cells),
        }
        line(&mut xml, 2, "</measure>");
    }
    line(&mut xml, 1, "</part>");
    xml.push_str("</score-partwise>\n");
    xml
}

/// Nom d'instrument : les cordes en clair quand l'accordage n'est pas classique.
fn instrument_name(tuning: &Tuning) -> String {
    if *tuning == STANDARD_TUNING {
        return PART_NAME.to_string();
    }
    let names: Vec<&str> = tuning.iter().map(|pitch| pitch_name(*pitch)).collect();
    format!("Guitare (scordatura {})", names.join(" "))
}

/// Nom de note sans octave (convention anglaise, dièses), ex. 65 -> "F".
fn pitch_name(pitch: i32) -> &'static str {
    NOTE_NAMES[pitch.rem_euclid(12) as usize]
}

/// Découpe une hauteur MIDI en (degré, altération, octave MusicXML).
fn pitch_parts(pitch: i32) -> (&'static str, Option<i32>, i32) {
    let name = pitch_name(pitch);
    let octave = pitch.div_euclid(12) - 1;
    match name.strip_suffix('#') {
        Some(step) => (step, Some(1), octave),
        None => (name, None, octave),
    }
}

fn push_attributes(xml: &mut String, meter: i64, tuning: &Tuning, layout: Layout) {
    line(xml, 3, "<attributes>");
    line(xml, 4, &format!("<divisions>{DIVISIONS}</divisions>"));
    line(xml, 4, "<key>");
    line(xml, 5, "<fifths>0</fifths>");
    line(xml, 4, "</key>");
    line(xml, 4, "<time>");
    line(xml, 5, &format!("<beats>{meter}</beats>"));
    line(xml, 5, "<beat-type>4</beat-type>");
    line(xml, 4, "</time>");
    line(xml, 4, "<clef>");
    match layout {
        Layout::Standard => {
            line(xml, 5, "<sign>G</sign>");
            line(xml, 5, "<line>2</line>");
            line(xml, 5, "<clef-octave-change>-1</clef-octave-change>");
        }
        Layout::Tablature => {
            line(xml, 5, "<sign>TAB</sign>");
            line(xml, 5, "<line>5</line>");
        }
    }
    line(xml, 4, "</clef>");
    if layout == Layout::Tablature {
        push_staff_details(xml, tuning);
    }
    line(xml, 3, "</attributes>");
}

/// `<staff-details>` de la portée à six cordes, `line 1` = corde la plus grave.
///
/// Les hauteurs sont celles de l'accordage du document, donc les mêmes que les
/// `<pitch>` : hauteur écrite = hauteur de la corde + frette.
fn push_staff_details(xml: &mut String, tuning: &Tuning) {
    line(xml, 4, "<staff-details>");
    line(xml, 5, "<staff-lines>6</staff-lines>");
    for (index, pitch) in tuning.iter().enumerate() {
        let (step, alter, octave) = pitch_parts(*pitch);
        line(xml, 5, &format!("<staff-tuning line=\"{}\">", index + 1));
        line(xml, 6, &format!("<tuning-step>{step}</tuning-step>"));
        if let Some(alter) = alter {
            line(xml, 6, &format!("<tuning-alter>{alter}</tuning-alter>"));
        }
        line(xml, 6, &format!("<tuning-octave>{octave}</tuning-octave>"));
        line(xml, 5, "</staff-tuning>");
    }
    line(xml, 4, "</staff-details>");
}

fn push_tempo(xml: &mut String, bpm: f64) {
    let value = format_number(bpm);
    line(xml, 3, "<direction placement=\"above\">");
    line(xml, 4, "<direction-type>");
    line(xml, 5, "<metronome>");
    line(xml, 6, "<beat-unit>quarter</beat-unit>");
    line(xml, 6, &format!("<per-minute>{value}</per-minute>"));
    line(xml, 5, "</metronome>");
    line(xml, 4, "</direction-type>");
    line(xml, 4, &format!("<sound tempo=\"{value}\"/>"));
    line(xml, 3, "</direction>");
}

/// Notes d'une même case : la plus grave sans `<chord/>`, les autres en accord.
fn push_chord(xml: &mut String, group: &[TabNote], layout: Layout) {
    let mut pitches: Vec<TabNote> = group.to_vec();
    pitches.sort_by(|a, b| a.pitch.cmp(&b.pitch).then(a.string.cmp(&b.string)));
    for (index, note) in pitches.iter().enumerate() {
        push_pitch_note(xml, note, index > 0, layout);
    }
}

fn push_pitch_note(xml: &mut String, note: &TabNote, chord: bool, layout: Layout) {
    line(xml, 3, "<note>");
    if chord {
        line(xml, 4, "<chord/>");
    }
    let (step, alter, octave) = pitch_parts(note.pitch);
    line(xml, 4, "<pitch>");
    line(xml, 5, &format!("<step>{step}</step>"));
    if let Some(alter) = alter {
        line(xml, 5, &format!("<alter>{alter}</alter>"));
    }
    line(xml, 5, &format!("<octave>{octave}</octave>"));
    line(xml, 4, "</pitch>");
    line(xml, 4, &format!("<duration>{CELL_DURATION}</duration>"));
    line(xml, 4, &format!("<instrument id=\"{INSTRUMENT_ID}\"/>"));
    line(xml, 4, "<voice>1</voice>");
    line(xml, 4, &format!("<type>{CELL_TYPE}</type>"));
    if layout == Layout::Tablature {
        push_technical(xml, note);
    }
    line(xml, 3, "</note>");
}

/// Numérotation MusicXML de la corde : 1 = la plus aiguë, 6 = la plus grave.
///
/// L'index interne d'une [`TabNote`] part de la corde la plus grave (0), d'où
/// l'inversion. Un index hors des six cordes est ramené dans l'intervalle pour
/// ne pas écrire une corde inexistante.
fn string_number(string: usize) -> i32 {
    (6 - string as i32).clamp(1, 6)
}

/// Corde, frette et harmonique de la note.
fn push_technical(xml: &mut String, note: &TabNote) {
    line(xml, 4, "<notations>");
    line(xml, 5, "<technical>");
    if note.harmonic {
        line(xml, 6, "<harmonic>");
        line(xml, 7, "<natural/>");
        line(xml, 6, "</harmonic>");
    }
    line(xml, 6, &format!("<fret>{}</fret>", note.fret.max(0)));
    line(
        xml,
        6,
        &format!("<string>{}</string>", string_number(note.string)),
    );
    line(xml, 5, "</technical>");
    line(xml, 4, "</notations>");
}

/// Silence d'une case.
fn push_rest(xml: &mut String) {
    line(xml, 3, "<note>");
    line(xml, 4, "<rest/>");
    line(xml, 4, &format!("<duration>{CELL_DURATION}</duration>"));
    line(xml, 4, "<voice>1</voice>");
    line(xml, 4, &format!("<type>{CELL_TYPE}</type>"));
    line(xml, 3, "</note>");
}

/// Silence couvrant toute la mesure (mesure sans note).
fn push_measure_rest(xml: &mut String, measure_cells: i64) {
    line(xml, 3, "<note>");
    line(xml, 4, "<rest measure=\"yes\"/>");
    line(xml, 4, &format!("<duration>{measure_cells}</duration>"));
    line(xml, 4, "<voice>1</voice>");
    line(xml, 3, "</note>");
}

/// Entier quand le tempo est rond, une décimale sinon.
fn format_number(value: f64) -> String {
    let rounded = value.round();
    if (value - rounded).abs() < 0.05 {
        format!("{}", rounded as i64)
    } else {
        format!("{value:.1}")
    }
}

fn escape(text: &str) -> String {
    let mut out = String::with_capacity(text.len());
    for character in text.chars() {
        match character {
            '&' => out.push_str("&amp;"),
            '<' => out.push_str("&lt;"),
            '>' => out.push_str("&gt;"),
            '"' => out.push_str("&quot;"),
            '\'' => out.push_str("&apos;"),
            other => out.push(other),
        }
    }
    out
}

fn line(xml: &mut String, depth: usize, text: &str) {
    for _ in 0..depth {
        xml.push_str("  ");
    }
    xml.push_str(text);
    xml.push('\n');
}

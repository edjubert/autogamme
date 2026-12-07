//! Rendu du MIDI de lecture et du PDF de tablature.
//!
//! - write_playback_midi : note = hauteur de corde à vide + frette, début à
//!   grid.time_for_cell(cell), fin = max(fin d'origine, 60 % de la case),
//!   programme 24 (guitare nylon), vélocité 80, tempo initial = tempo médian.
//! - tab_to_pdf : A4 portrait, marges 40 pt, libellé de corde à gauche (16 pt),
//!   2 mesures par système selon beats_per_bar (4 cases par temps), barres de
//!   mesure épaisses et temps fins, repère "tempo N" au-dessus de chaque système
//!   (gras si écart > 12 % avec le système précédent), systèmes sans note
//!   sautés, titre + numéro de page.
//!
//! Deux écarts assumés avec le rendu reportlab : les harmoniques sont marquées
//! par un losange vectoriel et non par le glyphe ◇ (absent de l'encodage WinAnsi
//! des polices standard), et le titre est raccourci au lieu d'être découpé par un
//! chemin de clipping.

use std::collections::BTreeMap;
use std::fs::File;
use std::io::{BufWriter, Write};
use std::path::Path;

use anyhow::{Context, Result};
use auto_sheet_model::{Grid, TabNote, Tuning, CELLS_PER_BEAT};
use midly::num::{u15, u24, u28, u4, u7};
use midly::{Format, Header, MetaMessage, MidiMessage, Smf, Timing, TrackEvent, TrackEventKind};
use printpdf::path::{PaintMode, WindingOrder};
use printpdf::{
    BuiltinFont, Color, Greyscale, IndirectFontRef, Line, Mm, PdfDocument, PdfLayerReference,
    Point, Polygon, Rect,
};

/// Programme General MIDI de la guitare classique (nylon).
pub const GUITAR_PROGRAM: u8 = 24;

/// Vélocité des notes du MIDI de lecture.
pub const VELOCITY: u8 = 80;

/// Durée minimale d'une note, en fraction de la case (miroir de playback.py).
const MIN_CELL_FRACTION: f64 = 0.6;

/// Résolution du MIDI produit, en ticks par noire.
const TICKS_PER_BEAT: u16 = 480;

/// Écrit le MIDI de lecture correspondant aux notes de tablature.
///
/// Une seule piste, au format 0. `read_midi` du modèle repart d'un tempo de
/// 120 BPM au début de chaque piste, donc un tempo placé dans une piste séparée
/// (ce que fait pretty_midi, en format 1) serait perdu à la relecture. Le format
/// 0 est aussi celui que lit AVMIDIPlayer côté application macOS.
pub fn write_playback_midi(
    notes: &[TabNote],
    grid: &Grid,
    tuning: &Tuning,
    out: &Path,
) -> Result<()> {
    let bpm = grid.tempo_bpm(None);
    // Un tempo nul ou non fini (grille dégénérée) rendrait le MIDI illisible.
    let bpm = if bpm.is_finite() && bpm > 0.0 {
        bpm
    } else {
        120.0
    };
    let ticks_per_second = TICKS_PER_BEAT as f64 * bpm / 60.0;
    let tempo_us = (60_000_000.0 / bpm).round().clamp(1.0, u32::MAX as f64) as u32;

    // Notes jouées, avec raccourcissement des chevauchements de même hauteur :
    // un synthé ignore un note on tant que la note précédente de même hauteur
    // n'est pas relâchée, ce qui faisait disparaître des notes rapides.
    let mut played: Vec<(u8, f64, f64)> = Vec::with_capacity(notes.len());
    for note in notes {
        let Some(open) = tuning.get(note.string) else {
            continue;
        };
        let pitch = open + note.fret;
        if !(0..=127).contains(&pitch) {
            continue;
        }
        let (cell_start, cell_end) = grid.cell_span(note.cell);
        let end = note
            .end
            .max(cell_start + (cell_end - cell_start) * MIN_CELL_FRACTION);
        played.push((pitch as u8, cell_start.max(0.0), end));
    }
    played.sort_by(|a, b| a.0.cmp(&b.0).then(a.1.partial_cmp(&b.1).unwrap()));
    for index in 0..played.len().saturating_sub(1) {
        if played[index].0 != played[index + 1].0 {
            continue;
        }
        let limit = played[index + 1].1 - 0.01;
        if played[index].2 > limit {
            played[index].2 = (played[index].1 + 0.005).max(limit);
        }
    }

    // (tick, ordre, hauteur) : à tick égal les note off passent avant les note on.
    let mut events: Vec<(u64, u8, u8)> = Vec::with_capacity(played.len() * 2);
    for (pitch, start, end) in played {
        let start_tick = (start * ticks_per_second).round().max(0.0) as u64;
        let end_tick = (end * ticks_per_second)
            .round()
            .max(start_tick as f64 + 1.0) as u64;
        events.push((start_tick, 1, pitch));
        events.push((end_tick, 0, pitch));
    }
    events.sort_unstable();

    let mut track: Vec<TrackEvent> = Vec::with_capacity(events.len() + 4);
    track.push(track_event(
        0,
        TrackEventKind::Meta(MetaMessage::TrackName(b"guitare")),
    ));
    track.push(track_event(
        0,
        TrackEventKind::Meta(MetaMessage::Tempo(u24::new(tempo_us))),
    ));
    track.push(track_event(
        0,
        TrackEventKind::Midi {
            channel: u4::new(0),
            message: MidiMessage::ProgramChange {
                program: u7::new(GUITAR_PROGRAM),
            },
        },
    ));
    let mut cursor = 0_u64;
    for (tick, order, key) in events {
        let delta = tick
            .saturating_sub(cursor)
            .min(u28::max_value().as_int() as u64);
        cursor = tick;
        let message = if order == 1 {
            MidiMessage::NoteOn {
                key: u7::new(key),
                vel: u7::new(VELOCITY),
            }
        } else {
            MidiMessage::NoteOff {
                key: u7::new(key),
                vel: u7::new(0),
            }
        };
        track.push(track_event(
            delta as u32,
            TrackEventKind::Midi {
                channel: u4::new(0),
                message,
            },
        ));
    }
    track.push(track_event(
        0,
        TrackEventKind::Meta(MetaMessage::EndOfTrack),
    ));

    let mut smf = Smf::new(Header::new(
        Format::SingleTrack,
        Timing::Metrical(u15::new(TICKS_PER_BEAT)),
    ));
    smf.tracks.push(track);

    let mut writer = BufWriter::new(
        File::create(out).with_context(|| format!("création de {}", out.display()))?,
    );
    smf.write_std(&mut writer)
        .with_context(|| format!("écriture de {}", out.display()))?;
    writer
        .flush()
        .with_context(|| format!("écriture de {}", out.display()))?;
    Ok(())
}

/// Événement de piste avec son delta en ticks depuis le précédent.
fn track_event(delta: u32, kind: TrackEventKind) -> TrackEvent {
    TrackEvent {
        delta: u28::new(delta),
        kind,
    }
}

/// Dimensions A4 portrait, en points.
const PAGE_W: f64 = 595.28;
const PAGE_H: f64 = 841.89;

/// Marge de page, en points.
const MARGIN: f64 = 40.0;

/// Largeur réservée aux noms de cordes, à gauche des six lignes.
const LABEL_W: f64 = 16.0;

/// Écart entre deux lignes de cordes, en points.
const LINE_GAP: f64 = 14.0;

/// Nombre de mesures empilées dans un système.
const BARS_PER_SYSTEM: i64 = 2;

/// Corps du texte du titre, réduit au-delà de `TITLE_SHRINK_CHARS` caractères.
const TITLE_SIZE: f64 = 11.0;
const TITLE_SMALL_SIZE: f64 = 8.0;
const TITLE_SHRINK_CHARS: usize = 80;
const TITLE_MAX_CHARS: usize = 120;

/// Corps des numéros de frette, et décalage de leur ligne de base sous la corde.
const FRET_SIZE: f64 = 7.0;
const FRET_BASELINE: f64 = 2.5;

/// Losange des harmoniques : largeur (et hauteur) du tracé, et écart au chiffre.
const DIAMOND_W: f64 = 3.0;
const DIAMOND_GAP: f64 = 1.0;

/// Écrit le PDF de tablature.
pub fn tab_to_pdf(
    notes: &[TabNote],
    grid: &Grid,
    tuning: &Tuning,
    beats_per_bar: u8,
    title: &str,
    out: &Path,
) -> Result<()> {
    // Miroir de tab_pdf.py : la mesure demandée est bornée à 2..7 temps.
    let beats_per_bar = beats_per_bar.clamp(2, 7) as i64;
    let cells_per_bar = CELLS_PER_BEAT * beats_per_bar;
    let cells_per_system = cells_per_bar * BARS_PER_SYSTEM;
    let usable_w = PAGE_W - 2.0 * MARGIN - LABEL_W;
    let cell_w = usable_w / cells_per_system as f64;
    let system_h = LINE_GAP * 5.0 + 34.0;
    let systems_per_page = (((PAGE_H - 2.0 * MARGIN - 40.0) / system_h).floor() as i64).max(1);
    let max_cell = notes.iter().map(|note| note.cell).max().unwrap_or(0);
    let total_systems = max_cell.div_euclid(cells_per_system) + 1;

    let mut by_cell: BTreeMap<i64, Vec<&TabNote>> = BTreeMap::new();
    for note in notes {
        by_cell.entry(note.cell).or_default().push(note);
    }

    // Les systèmes sans aucune note (silences, applaudissements) sont sautés.
    let mut systems: Vec<i64> = (0..total_systems)
        .filter(|system| {
            let first = system * cells_per_system;
            (first..first + cells_per_system).any(|cell| by_cell.contains_key(&cell))
        })
        .collect();
    if systems.is_empty() {
        systems.push(0);
    }

    let (doc, page, layer) = PdfDocument::new(title, mm(PAGE_W), mm(PAGE_H), "tablature");
    let regular = doc
        .add_builtin_font(BuiltinFont::Helvetica)
        .context("police Helvetica du PDF")?;
    let bold = doc
        .add_builtin_font(BuiltinFont::HelveticaBold)
        .context("police Helvetica-Bold du PDF")?;
    let mut painter = Painter {
        layer: doc.get_page(page).get_layer(layer),
        regular: &regular,
        bold: &bold,
    };

    let names = auto_sheet_tab::tuning_names(tuning);
    let mut previous_bpm: Option<f64> = None;
    for (drawn, system) in systems.iter().copied().enumerate() {
        let row_in_page = drawn as i64 % systems_per_page;
        if row_in_page == 0 {
            if drawn > 0 {
                let (next_page, next_layer) = doc.add_page(mm(PAGE_W), mm(PAGE_H), "tablature");
                painter.layer = doc.get_page(next_page).get_layer(next_layer);
            }
            let (shown, size) = title_layout(title);
            painter.text(&shown, size, MARGIN, PAGE_H - MARGIN + 12.0, true, 0.0);
            painter.text_right(
                &format!("page {}", drawn as i64 / systems_per_page + 1),
                8.0,
                PAGE_W - MARGIN,
                PAGE_H - MARGIN + 12.0,
                0.0,
            );
        }
        let y_top = PAGE_H - MARGIN - 34.0 - row_in_page as f64 * system_h;
        if notes.is_empty() {
            painter.text("Aucune note détectée.", 8.0, MARGIN, y_top, false, 0.0);
            break;
        }

        // Repère de tempo local du système, en gras aux changements de section.
        let bpm = grid.tempo_bpm(Some(system * cells_per_system));
        let changed = match previous_bpm {
            None => true,
            Some(previous) => (bpm - previous).abs() > 0.12 * previous,
        };
        painter.text(
            &format!("tempo {bpm:.0}"),
            7.0,
            MARGIN + LABEL_W,
            y_top + 10.0,
            changed,
            0.35,
        );
        previous_bpm = Some(bpm);

        // Les 6 lignes, de la corde aiguë (haut) à la corde grave (bas).
        for row in 0..6 {
            let y = y_top - row as f64 * LINE_GAP;
            painter.line(MARGIN + LABEL_W, y, PAGE_W - MARGIN, y, 0.7, 0.2);
            painter.text(&names[5 - row], 8.0, MARGIN, y - 3.0, false, 0.0);
        }
        // Barres verticales : temps fins, mesures épaisses.
        for beat in 0..=cells_per_system / CELLS_PER_BEAT {
            let cell = beat * CELLS_PER_BEAT;
            let x = MARGIN + LABEL_W + cell as f64 * cell_w;
            let is_bar = cell % cells_per_bar == 0;
            let gray = if is_bar { 0.45 } else { 0.78 };
            let thickness = if is_bar || beat == 0 { 1.1 } else { 0.4 };
            painter.line(x, y_top, x, y_top - LINE_GAP * 5.0, thickness, gray);
        }
        // Numéros de frette centrés dans leur case.
        let first_cell = system * cells_per_system;
        let last_cell = ((system + 1) * cells_per_system).min(max_cell + 1);
        for cell in first_cell..last_cell {
            let x = MARGIN + LABEL_W + cell.rem_euclid(cells_per_system) as f64 * cell_w;
            let mut per_string: BTreeMap<usize, &TabNote> = BTreeMap::new();
            for note in by_cell.get(&cell).into_iter().flatten() {
                let kept = per_string.entry(note.string).or_insert(note);
                if note.fret > kept.fret {
                    *kept = note;
                }
            }
            for (string, note) in per_string {
                let y = y_top - (5 - string) as f64 * LINE_GAP;
                let center = x + cell_w / 2.0;
                painter.fill_rect(center - 6.0, y + 4.0, center + 6.0, y - 4.0, 1.0);
                let digits = note.fret.to_string();
                if note.harmonic {
                    // Losange vectoriel puis numéro, l'ensemble centré dans la case.
                    let digits_w = text_width(&digits, FRET_SIZE);
                    let left = center - (DIAMOND_W + DIAMOND_GAP + digits_w) / 2.0;
                    painter.fill_diamond(left + DIAMOND_W / 2.0, y, DIAMOND_W, 0.0);
                    painter.text(
                        &digits,
                        FRET_SIZE,
                        left + DIAMOND_W + DIAMOND_GAP,
                        y - FRET_BASELINE,
                        false,
                        0.0,
                    );
                } else {
                    painter.text_centered(&digits, FRET_SIZE, center, y - FRET_BASELINE, 0.0);
                }
            }
        }
    }

    let mut writer = BufWriter::new(
        File::create(out).with_context(|| format!("création de {}", out.display()))?,
    );
    doc.save(&mut writer)
        .with_context(|| format!("écriture de {}", out.display()))?;
    writer
        .flush()
        .with_context(|| format!("écriture de {}", out.display()))?;
    Ok(())
}

/// Convertisseur points -> millimètres, unité attendue par printpdf.
fn mm(pt: f64) -> Mm {
    Mm((pt * 0.352_777_8) as f32)
}

/// Gris d'une couleur de trait ou de remplissage (0 = noir, 1 = blanc).
fn gray(level: f64) -> Color {
    Color::Greyscale(Greyscale::new(level as f32, None))
}

/// Texte et corps du titre à dessiner.
///
/// Au-delà de 80 caractères la police passe de 11 à 8 pt, et au-delà de 120 le
/// titre est tronqué avec « … ». Ça remplace le chemin de clipping de reportlab :
/// le titre ne doit pas déborder sur le numéro de page.
fn title_layout(title: &str) -> (String, f64) {
    let count = title.chars().count();
    if count <= TITLE_SHRINK_CHARS {
        return (title.to_string(), TITLE_SIZE);
    }
    if count <= TITLE_MAX_CHARS {
        return (title.to_string(), TITLE_SMALL_SIZE);
    }
    let mut shown: String = title.chars().take(TITLE_MAX_CHARS - 1).collect();
    shown.push('…');
    (shown, TITLE_SMALL_SIZE)
}

/// Largeur approchée d'un texte en Helvetica, en points.
///
/// Les chiffres et les lettres courantes font 556 unités pour 1000 dans l'AFM
/// Helvetica, l'espace 278. Suffisant pour centrer les numéros de frette et
/// aligner le numéro de page, les seuls textes mesurés.
fn text_width(text: &str, size: f64) -> f64 {
    text.chars()
        .map(|c| if c == ' ' { 0.278 } else { 0.556 })
        .sum::<f64>()
        * size
}

/// Petit habillage de la couche PDF courante : polices, texte, traits.
struct Painter<'a> {
    layer: PdfLayerReference,
    regular: &'a IndirectFontRef,
    bold: &'a IndirectFontRef,
}

impl Painter<'_> {
    /// Texte aligné à gauche sur `x`, à la ligne de base `y`, en points.
    fn text(&self, text: &str, size: f64, x: f64, y: f64, bold: bool, level: f64) {
        self.layer.set_fill_color(gray(level));
        let font = if bold { self.bold } else { self.regular };
        self.layer.use_text(text, size as f32, mm(x), mm(y), font);
    }

    /// Texte centré horizontalement sur `x`.
    fn text_centered(&self, text: &str, size: f64, x: f64, y: f64, level: f64) {
        self.text(
            text,
            size,
            x - text_width(text, size) / 2.0,
            y,
            false,
            level,
        );
    }

    /// Texte aligné à droite sur `x`.
    fn text_right(&self, text: &str, size: f64, x: f64, y: f64, level: f64) {
        self.text(text, size, x - text_width(text, size), y, false, level);
    }

    /// Trait d'épaisseur et de gris donnés, entre deux points.
    fn line(&self, x1: f64, y1: f64, x2: f64, y2: f64, thickness: f64, level: f64) {
        self.layer.set_outline_color(gray(level));
        self.layer.set_outline_thickness(thickness as f32);
        self.layer.add_line(Line::from_iter([
            (Point::new(mm(x1), mm(y1)), false),
            (Point::new(mm(x2), mm(y2)), false),
        ]));
    }

    /// Rectangle plein (deux coins opposés donnés dans n'importe quel ordre).
    fn fill_rect(&self, x1: f64, y1: f64, x2: f64, y2: f64, level: f64) {
        self.layer.set_fill_color(gray(level));
        self.layer.add_rect(Rect::new(
            mm(x1.min(x2)),
            mm(y1.min(y2)),
            mm(x1.max(x2)),
            mm(y1.max(y2)),
        ));
    }

    /// Losange plein centré sur `(cx, cy)`, de `width` de large et de haut.
    fn fill_diamond(&self, cx: f64, cy: f64, width: f64, level: f64) {
        let half = width / 2.0;
        let ring = vec![
            (Point::new(mm(cx - half), mm(cy)), false),
            (Point::new(mm(cx), mm(cy + half)), false),
            (Point::new(mm(cx + half), mm(cy)), false),
            (Point::new(mm(cx), mm(cy - half)), false),
        ];
        self.layer.set_fill_color(gray(level));
        self.layer.add_polygon(Polygon {
            rings: vec![ring],
            mode: PaintMode::Fill,
            winding_order: WindingOrder::NonZero,
        });
    }
}

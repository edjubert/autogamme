//! PDF de tablature : en-tête, taille, pagination et écrasement du fichier.

use std::path::{Path, PathBuf};

use auto_sheet_model::{Grid, TabNote, STANDARD_TUNING};
use auto_sheet_render::tab_to_pdf;
use printpdf::lopdf;
use printpdf::lopdf::content::Operation;
use printpdf::lopdf::Object;

fn fixtures() -> PathBuf {
    PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../fixtures")
}

/// Opérations de contenu de la première page du PDF.
fn first_page_operations(path: &Path) -> anyhow::Result<Vec<Operation>> {
    let doc = lopdf::Document::load(path)?;
    let id = *doc.get_pages().values().next().expect("une page au moins");
    Ok(doc.get_and_decode_page_content(id)?.operations)
}

/// Coordonnées d'une opération de tracé, en points.
fn coordinates(operation: &Operation) -> Option<(f32, f32)> {
    match (operation.operands.first()?, operation.operands.get(1)?) {
        (Object::Real(x), Object::Real(y)) => Some((*x, *y)),
        (Object::Integer(x), Object::Integer(y)) => Some((*x as f32, *y as f32)),
        _ => None,
    }
}

/// Polygones remplis (losanges) du flux de contenu, sommets en points.
fn filled_polygons(operations: &[Operation]) -> Vec<Vec<(f32, f32)>> {
    let mut polygons = Vec::new();
    let mut current: Vec<(f32, f32)> = Vec::new();
    for operation in operations {
        match operation.operator.as_str() {
            "m" => {
                current.clear();
                current.extend(coordinates(operation));
            }
            "l" => current.extend(coordinates(operation)),
            "re" | "S" | "s" => current.clear(),
            "f" | "f*" => {
                if current.len() >= 3 {
                    polygons.push(std::mem::take(&mut current));
                }
                current.clear();
            }
            _ => {}
        }
    }
    polygons
}

/// Textes dessinés, avec la position du curseur de texte.
///
/// Les chaînes du PDF sont encodées en WinAnsi (polices standard), d'où le
/// décodage explicite avant comparaison.
fn drawn_texts(operations: &[Operation]) -> Vec<(f32, f32, String)> {
    let mut cursor = (0.0, 0.0);
    let mut texts = Vec::new();
    for operation in operations {
        match operation.operator.as_str() {
            "Td" => {
                if let Some(point) = coordinates(operation) {
                    cursor = point;
                }
            }
            "Tj" => {
                if let Some(Object::String(bytes, _)) = operation.operands.first() {
                    let text = lopdf::Document::decode_text(Some("WinAnsiEncoding"), bytes);
                    texts.push((cursor.0, cursor.1, text));
                }
            }
            _ => {}
        }
    }
    texts
}

/// Corps de la première police utilisée, celle du titre.
fn first_font_size(operations: &[Operation]) -> Option<f32> {
    operations
        .iter()
        .find(|operation| operation.operator == "Tf")
        .and_then(|operation| match operation.operands.get(1) {
            Some(Object::Real(size)) => Some(*size),
            Some(Object::Integer(size)) => Some(*size as f32),
            _ => None,
        })
}

/// Six cordes à vide, une par case, comme `tiny.mid` (0,5 s d'écart).
fn open_string_notes() -> Vec<TabNote> {
    (0..6)
        .map(|string| TabNote {
            start: 0.0,
            end: 0.0,
            pitch: STANDARD_TUNING[string],
            string,
            fret: 0,
            cell: string as i64 * 4,
            harmonic: false,
        })
        .collect()
}

#[test]
fn pdf_starts_with_header_and_overwrites() -> anyhow::Result<()> {
    let out = std::env::temp_dir().join("auto_sheet_render_tab.pdf");
    let grid = Grid::uniform(0.125);
    let notes = open_string_notes();

    tab_to_pdf(&notes, &grid, &STANDARD_TUNING, 4, "tiny", &out)?;
    let first = std::fs::read(&out)?;
    assert!(first.starts_with(b"%PDF"), "en-tête PDF absent");
    assert!(
        first.len() > 1024,
        "PDF trop petit : {} octets",
        first.len()
    );

    tab_to_pdf(&notes, &grid, &STANDARD_TUNING, 4, "tiny", &out)?;
    let second = std::fs::read(&out)?;
    assert!(
        second.starts_with(b"%PDF"),
        "en-tête PDF absent au second appel"
    );
    assert!(
        second.len() > 1024,
        "PDF trop petit au second appel : {} octets",
        second.len()
    );
    // Un fichier écrasé, pas concaténé : la taille reste celle d'un seul PDF.
    let delta = (second.len() as f64 - first.len() as f64).abs();
    assert!(
        delta < first.len() as f64 * 0.1,
        "tailles incohérentes entre les deux appels : {} puis {}",
        first.len(),
        second.len()
    );

    let pages = lopdf::Document::load(&out)?.get_pages().len();
    assert_eq!(pages, 1, "les six cordes à vide tiennent sur une page");

    std::fs::remove_file(&out).ok();
    Ok(())
}

#[test]
fn systems_paginate_and_skip_empty_ones() -> anyhow::Result<()> {
    let out = std::env::temp_dir().join("auto_sheet_render_tab_pages.pdf");
    let grid = Grid::uniform(0.125);
    // 4/4 : 32 cases par système. Dix systèmes, dont un vide (case 96) sauté.
    let notes: Vec<TabNote> = (0..10)
        .filter(|index| *index != 3)
        .map(|index| TabNote {
            start: 0.0,
            end: 0.0,
            pitch: STANDARD_TUNING[0] + 3,
            string: 0,
            fret: 3,
            cell: index as i64 * 32,
            harmonic: index % 2 == 0,
        })
        .collect();

    tab_to_pdf(&notes, &grid, &STANDARD_TUNING, 4, "systèmes", &out)?;

    let bytes = std::fs::read(&out)?;
    assert!(bytes.starts_with(b"%PDF"));
    let pages = lopdf::Document::load(&out)?.get_pages().len();
    // Neuf systèmes dessinés, six par page.
    assert_eq!(pages, 2, "pages du PDF");

    std::fs::remove_file(&out).ok();
    Ok(())
}

#[test]
fn empty_tablature_still_writes_a_page() -> anyhow::Result<()> {
    let out = std::env::temp_dir().join("auto_sheet_render_tab_empty.pdf");
    tab_to_pdf(
        &[],
        &Grid::uniform(0.125),
        &STANDARD_TUNING,
        4,
        "vide",
        &out,
    )?;

    let bytes = std::fs::read(&out)?;
    assert!(bytes.starts_with(b"%PDF"));
    assert_eq!(lopdf::Document::load(&out)?.get_pages().len(), 1);

    std::fs::remove_file(&out).ok();
    Ok(())
}

#[test]
fn fixtures_are_available() {
    assert!(fixtures().join("tiny.mid").is_file());
}

#[test]
fn harmonic_notes_draw_a_diamond_before_the_fret() -> anyhow::Result<()> {
    let out = std::env::temp_dir().join("auto_sheet_render_tab_harmonics.pdf");
    let grid = Grid::uniform(0.125);
    let note = |harmonic: bool| TabNote {
        start: 0.0,
        end: 0.0,
        pitch: STANDARD_TUNING[0] + 12,
        string: 0,
        fret: 12,
        cell: 8,
        harmonic,
    };

    tab_to_pdf(&[note(false)], &grid, &STANDARD_TUNING, 4, "simple", &out)?;
    let plain = first_page_operations(&out)?;
    assert!(
        filled_polygons(&plain).is_empty(),
        "pas de losange sans harmonique"
    );

    tab_to_pdf(
        &[note(true)],
        &grid,
        &STANDARD_TUNING,
        4,
        "harmonique",
        &out,
    )?;
    let operations = first_page_operations(&out)?;
    let polygons = filled_polygons(&operations);
    assert_eq!(polygons.len(), 1, "un losange pour une harmonique");
    let ring = &polygons[0];
    assert_eq!(ring.len(), 4, "un losange a quatre sommets");

    let min_x = ring.iter().map(|(x, _)| *x).fold(f32::MAX, f32::min);
    let max_x = ring.iter().map(|(x, _)| *x).fold(f32::MIN, f32::max);
    let min_y = ring.iter().map(|(_, y)| *y).fold(f32::MAX, f32::min);
    let max_y = ring.iter().map(|(_, y)| *y).fold(f32::MIN, f32::max);
    assert!(
        (max_x - min_x - 3.0).abs() < 0.1,
        "largeur du losange : {}",
        max_x - min_x
    );
    assert!(
        (max_y - min_y - 3.0).abs() < 0.1,
        "hauteur du losange : {}",
        max_y - min_y
    );

    // Le numéro de frette est dessiné à droite du losange.
    let fret = drawn_texts(&operations)
        .into_iter()
        .find(|(_, _, text)| text == "12")
        .expect("numéro de frette");
    assert!(
        fret.0 > min_x,
        "le chiffre doit suivre le losange : {} <= {}",
        fret.0,
        min_x
    );

    std::fs::remove_file(&out).ok();
    Ok(())
}

#[test]
fn long_titles_shrink_then_truncate() -> anyhow::Result<()> {
    let out = std::env::temp_dir().join("auto_sheet_render_tab_title.pdf");
    let grid = Grid::uniform(0.125);
    let notes = open_string_notes();

    tab_to_pdf(&notes, &grid, &STANDARD_TUNING, 4, "koyunbaba", &out)?;
    let operations = first_page_operations(&out)?;
    assert_eq!(drawn_texts(&operations)[0].2, "koyunbaba");
    assert_eq!(first_font_size(&operations), Some(11.0), "titre court");

    let medium = "T".repeat(100);
    tab_to_pdf(&notes, &grid, &STANDARD_TUNING, 4, &medium, &out)?;
    let operations = first_page_operations(&out)?;
    assert_eq!(drawn_texts(&operations)[0].2, medium, "titre entier");
    assert_eq!(first_font_size(&operations), Some(8.0), "titre réduit");

    let long = "T".repeat(200);
    tab_to_pdf(&notes, &grid, &STANDARD_TUNING, 4, &long, &out)?;
    let operations = first_page_operations(&out)?;
    let shown = &drawn_texts(&operations)[0].2;
    assert_eq!(shown.chars().count(), 120, "longueur tronquée");
    assert_eq!(shown, &format!("{}…", "T".repeat(119)), "titre tronqué");
    assert_eq!(
        first_font_size(&operations),
        Some(8.0),
        "titre tronqué réduit"
    );

    std::fs::remove_file(&out).ok();
    Ok(())
}

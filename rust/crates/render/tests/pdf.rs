//! PDF de tablature : en-tête, taille, pagination et écrasement du fichier.

use std::path::PathBuf;

use auto_sheet_model::{Grid, TabNote, STANDARD_TUNING};
use auto_sheet_render::tab_to_pdf;
use printpdf::lopdf;

fn fixtures() -> PathBuf {
    PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../fixtures")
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

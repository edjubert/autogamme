//! Lecture et écriture de `tablature.json` (contrat `TabDocument` du crate model).

use std::path::Path;

use anyhow::{bail, Context, Result};
use auto_sheet_model::{TabDocument, TabDocumentNote, MAX_FRET};

/// Nom du document éditable dans un dossier de génération.
pub const TABLATURE: &str = "tablature.json";
/// Nom du manifeste dans un dossier de génération.
pub const MANIFEST: &str = "manifest.json";
/// Indice de la dernière corde (corde 0 = la plus grave).
pub const MAX_STRING: usize = 5;

pub fn path(dir: &Path) -> std::path::PathBuf {
    dir.join(TABLATURE)
}

/// Charge le document et vérifie sa structure (pas les frettes, laissées à
/// l'outil `review`).
pub fn load(dir: &Path) -> Result<TabDocument> {
    let file = path(dir);
    let data = std::fs::read(&file)
        .with_context(|| format!("tablature.json introuvable : {}", file.display()))?;
    let document: TabDocument = serde_json::from_slice(&data)
        .with_context(|| format!("JSON illisible : {}", file.display()))?;
    if document.tuning.len() != 6 {
        bail!("tablature.json : accordage à 6 cordes attendu");
    }
    for note in &document.notes {
        if note.string > MAX_STRING {
            bail!(
                "tablature.json : corde {} invalide (0 à {MAX_STRING}), case {}",
                note.string,
                note.cell
            );
        }
    }
    Ok(document)
}

/// Écrit le document trié par case puis corde, comme le fait le CLI.
pub fn save(dir: &Path, document: &TabDocument) -> Result<()> {
    let mut sorted = document.clone();
    sorted
        .notes
        .sort_by(|a, b| a.cell.cmp(&b.cell).then(a.string.cmp(&b.string)));
    sorted
        .notes
        .dedup_by(|a, b| a.cell == b.cell && a.string == b.string);
    let file = path(dir);
    // Tableau indente sur deux espaces, terminaison par un saut de ligne pour
    // que le fichier reste lisible en diff.
    let mut data = serde_json::to_vec_pretty(&sorted).context("sérialisation de tablature.json")?;
    data.push(b'\n');
    std::fs::write(&file, data)
        .with_context(|| format!("écriture impossible : {}", file.display()))?;
    Ok(())
}

pub fn validate_cell(cell: i64) -> Result<()> {
    if cell < 0 {
        bail!("cellule invalide : {cell} (0 ou plus attendu)");
    }
    Ok(())
}

pub fn validate_string(string: i64) -> Result<()> {
    if !(0..=MAX_STRING as i64).contains(&string) {
        bail!("corde invalide : {string} (0 à {MAX_STRING} attendu, 0 = corde la plus grave)");
    }
    Ok(())
}

pub fn validate_fret(fret: i64) -> Result<()> {
    if !(0..=MAX_FRET as i64).contains(&fret) {
        bail!("frette invalide : {fret} (0 à {MAX_FRET} attendu)");
    }
    Ok(())
}

/// Vérifie une position complète avant de toucher au document.
pub fn validate_note(cell: i64, string: i64, fret: i64) -> Result<()> {
    validate_cell(cell)?;
    validate_string(string)?;
    validate_fret(fret)
}

/// Construit une note depuis des entiers validés.
pub fn note(cell: i64, string: i64, fret: i64, harmonic: bool) -> TabDocumentNote {
    TabDocumentNote {
        cell,
        string: string as usize,
        fret: fret as i32,
        harmonic,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn temp_dir() -> std::path::PathBuf {
        static COUNTER: std::sync::atomic::AtomicUsize = std::sync::atomic::AtomicUsize::new(0);
        let id = COUNTER.fetch_add(1, std::sync::atomic::Ordering::Relaxed);
        let path =
            std::env::temp_dir().join(format!("auto-sheet-mcp-doc-{}-{id}", std::process::id()));
        std::fs::create_dir_all(&path).expect("dossier temporaire");
        path
    }

    #[test]
    fn roundtrips_a_document() {
        let dir = temp_dir();
        let document = TabDocument {
            tuning: vec![40, 45, 50, 55, 59, 64],
            beats_per_bar: Some(4),
            cell_ms: Some(125.0),
            beats: None,
            notes: vec![note(4, 2, 3, false), note(0, 0, 0, false)],
        };
        save(&dir, &document).expect("écriture");
        let loaded = load(&dir).expect("lecture");
        assert_eq!(loaded.notes.len(), 2);
        // Le fichier est trié par case puis corde.
        assert_eq!(loaded.notes[0].cell, 0);
        assert_eq!(loaded.notes[1].cell, 4);
        std::fs::remove_dir_all(&dir).ok();
    }

    #[test]
    fn rejects_out_of_range_positions() {
        assert!(validate_note(-1, 0, 0).is_err());
        assert!(validate_note(0, 6, 0).is_err());
        assert!(validate_note(0, 0, 25).is_err());
        assert!(validate_note(0, 5, 24).is_ok());
    }
}

//! Outils qui manipulent `tablature.json` : lecture filtrée, édition et
//! analyse (statistiques, passages suspects).

use std::collections::BTreeMap;
use std::path::Path;

use anyhow::{bail, Result};
use auto_sheet_model::{Grid, TabDocument, TabNote, Tuning, MAX_FRET};
use serde_json::{json, Value};

use crate::args::{
    optional_bool, optional_int, reject_unknown, required_int, required_string, Arguments,
};
use crate::document;
use crate::workspace::Workspace;

/// Plus de notes que de cordes dans une seule case : impossible à jouer.
const MAX_NOTES_PER_CELL: usize = 6;
/// Densité jugée suspecte, en notes par seconde locale.
const MAX_NOTES_PER_SECOND: f64 = 12.0;
/// Écart de main au-delà duquel un passage est signalé, en frettes.
const MAX_HAND_SHIFT: i32 = 5;
/// Hauteurs jouables sur une guitare (E1 à C7), pour repérer une tessiture
/// aberrante après changement d'accordage.
const PLAYABLE_LOW: i32 = 24;
const PLAYABLE_HIGH: i32 = 96;
/// Frettes où une harmonique naturelle est disponible.
const HARMONIC_FRETS: [i32; 4] = [5, 7, 12, 19];
/// Nombre de passages détaillés renvoyés pour chaque catégorie.
const MAX_REPORTED: usize = 100;

/// Document chargé et reconstruit en notes, grille et accordage.
struct Analysis {
    tab: TabDocument,
    notes: Vec<TabNote>,
    grid: Grid,
    tuning: Tuning,
}

fn analyse(dir: &Path) -> Result<Analysis> {
    let tab = document::load(dir)?;
    let (notes, grid, tuning) = tab.clone().into_notes()?;
    Ok(Analysis {
        tab,
        notes,
        grid,
        tuning,
    })
}

/// `tablature_read` : notes du document, filtrées.
pub fn read(args: &Arguments, workspace: &Workspace) -> Result<Value> {
    reject_unknown(args, &["dir", "cell_start", "cell_end", "string", "fret"])?;
    let dir = workspace.resolve_dir(&required_string(args, "dir")?)?;
    let tab = document::load(&dir)?;
    let cell_start = optional_int(args, "cell_start")?;
    let cell_end = optional_int(args, "cell_end")?;
    let string = optional_int(args, "string")?;
    let fret = optional_int(args, "fret")?;
    if let Some(value) = string {
        document::validate_string(value)?;
    }
    if let (Some(start), Some(end)) = (cell_start, cell_end) {
        if start > end {
            bail!("cell_start ({start}) doit être inférieur ou égal à cell_end ({end})");
        }
    }
    let mut selected: Vec<&auto_sheet_model::TabDocumentNote> = tab
        .notes
        .iter()
        .filter(|note| cell_start.is_none_or(|start| note.cell >= start))
        .filter(|note| cell_end.is_none_or(|end| note.cell <= end))
        .filter(|note| string.is_none_or(|value| note.string as i64 == value))
        .filter(|note| fret.is_none_or(|value| note.fret as i64 == value))
        .collect();
    selected.sort_by(|a, b| a.cell.cmp(&b.cell).then(a.string.cmp(&b.string)));
    Ok(json!({
        "dir": dir.display().to_string(),
        "tuning": tab.tuning,
        "cellMs": tab.cell_ms,
        "beatsPerBar": tab.beats_per_bar,
        "noteCount": tab.notes.len(),
        "count": selected.len(),
        "notes": selected,
    }))
}

/// `tablature_set_note` : ajoute ou remplace une note.
pub fn set_note(args: &Arguments, workspace: &Workspace) -> Result<Value> {
    reject_unknown(args, &["dir", "cell", "string", "fret", "harmonic"])?;
    let dir = workspace.resolve_dir(&required_string(args, "dir")?)?;
    let cell = required_int(args, "cell")?;
    let string = required_int(args, "string")?;
    let fret = required_int(args, "fret")?;
    let harmonic = optional_bool(args, "harmonic")?;
    document::validate_note(cell, string, fret)?;

    let mut tab = document::load(&dir)?;
    let position = tab
        .notes
        .iter()
        .position(|note| note.cell == cell && note.string as i64 == string);
    let replaced = position.is_some();
    let harmonic = harmonic
        .or_else(|| position.map(|index| tab.notes[index].harmonic))
        .unwrap_or(false);
    let note = document::note(cell, string, fret, harmonic);
    match position {
        Some(index) => tab.notes[index] = note.clone(),
        None => tab.notes.push(note.clone()),
    }
    document::save(&dir, &tab)?;
    Ok(json!({
        "dir": dir.display().to_string(),
        "action": if replaced { "replaced" } else { "added" },
        "note": note,
        "noteCount": tab.notes.len(),
    }))
}

/// `tablature_remove_note` : supprime la note d'une position.
pub fn remove_note(args: &Arguments, workspace: &Workspace) -> Result<Value> {
    reject_unknown(args, &["dir", "cell", "string"])?;
    let dir = workspace.resolve_dir(&required_string(args, "dir")?)?;
    let cell = required_int(args, "cell")?;
    let string = required_int(args, "string")?;
    document::validate_cell(cell)?;
    document::validate_string(string)?;

    let mut tab = document::load(&dir)?;
    let before = tab.notes.len();
    tab.notes
        .retain(|note| !(note.cell == cell && note.string as i64 == string));
    let removed = before - tab.notes.len();
    if removed > 0 {
        document::save(&dir, &tab)?;
    }
    Ok(json!({
        "dir": dir.display().to_string(),
        "cell": cell,
        "string": string,
        "removed": removed > 0,
        "removedCount": removed,
        "noteCount": tab.notes.len(),
    }))
}

/// `tablature_move_note` : déplace une note vers une autre case/corde.
pub fn move_note(args: &Arguments, workspace: &Workspace) -> Result<Value> {
    reject_unknown(
        args,
        &["dir", "from_cell", "from_string", "to_cell", "to_string"],
    )?;
    let dir = workspace.resolve_dir(&required_string(args, "dir")?)?;
    let from_cell = required_int(args, "from_cell")?;
    let from_string = required_int(args, "from_string")?;
    let to_cell = required_int(args, "to_cell")?;
    let to_string = required_int(args, "to_string")?;
    document::validate_note(from_cell, from_string, 0)?;
    document::validate_note(to_cell, to_string, 0)?;

    let mut tab = document::load(&dir)?;
    let source = tab
        .notes
        .iter()
        .position(|note| note.cell == from_cell && note.string as i64 == from_string);
    let Some(index) = source else {
        bail!("aucune note en case {from_cell}, corde {from_string}");
    };
    if tab.notes.iter().enumerate().any(|(other, note)| {
        other != index && note.cell == to_cell && note.string as i64 == to_string
    }) {
        bail!(
            "case {to_cell}, corde {to_string} déjà occupée : utiliser tablature_set_note pour remplacer"
        );
    }
    tab.notes[index].cell = to_cell;
    tab.notes[index].string = to_string as usize;
    let moved = tab.notes[index].clone();
    document::save(&dir, &tab)?;
    Ok(json!({
        "dir": dir.display().to_string(),
        "from": {"cell": from_cell, "string": from_string},
        "to": {"cell": to_cell, "string": to_string},
        "note": moved,
        "noteCount": tab.notes.len(),
    }))
}

/// Position de main par case : la frette la plus basse jouée.
fn hand_positions(notes: &[TabNote]) -> BTreeMap<i64, i32> {
    let mut positions: BTreeMap<i64, i32> = BTreeMap::new();
    for note in notes {
        positions
            .entry(note.cell)
            .and_modify(|fret| *fret = (*fret).min(note.fret))
            .or_insert(note.fret);
    }
    positions
}

/// Durée couverte par les notes, en secondes.
fn span_seconds(notes: &[TabNote], grid: &Grid) -> f64 {
    if notes.is_empty() {
        return 0.0;
    }
    let min_cell = notes.iter().map(|note| note.cell).min().unwrap_or(0);
    let max_cell = notes.iter().map(|note| note.cell).max().unwrap_or(0);
    let start = grid.time_for_cell(min_cell);
    let end = grid.time_for_cell(max_cell + 1);
    (end - start).max(0.0)
}

fn median(values: &[i32]) -> f64 {
    if values.is_empty() {
        return 0.0;
    }
    let mut sorted = values.to_vec();
    sorted.sort_unstable();
    let middle = sorted.len() / 2;
    if sorted.len().is_multiple_of(2) {
        (sorted[middle - 1] as f64 + sorted[middle] as f64) / 2.0
    } else {
        sorted[middle] as f64
    }
}

/// `tablature_stats` : synthèse jouable du document.
pub fn stats(args: &Arguments, workspace: &Workspace) -> Result<Value> {
    reject_unknown(args, &["dir"])?;
    let dir = workspace.resolve_dir(&required_string(args, "dir")?)?;
    let analysis = analyse(&dir)?;

    let frets: Vec<i32> = analysis.notes.iter().map(|note| note.fret).collect();
    let duration = span_seconds(&analysis.notes, &analysis.grid);
    let mut movement_total = 0i64;
    let mut movement_max = 0i64;
    let positions: Vec<i32> = hand_positions(&analysis.notes).into_values().collect();
    for pair in positions.windows(2) {
        let shift = (pair[1] - pair[0]).abs() as i64;
        movement_total += shift;
        movement_max = movement_max.max(shift);
    }
    let strings_used = analysis
        .notes
        .iter()
        .map(|note| note.string)
        .collect::<std::collections::BTreeSet<_>>()
        .len();
    let density = if duration > 0.0 {
        analysis.notes.len() as f64 / duration * 10.0
    } else {
        0.0
    };

    Ok(json!({
        "dir": dir.display().to_string(),
        "noteCount": analysis.notes.len(),
        "bpm": round1(analysis.grid.tempo_bpm(None)),
        "durationS": round2(duration),
        "cellMs": analysis.tab.cell_ms,
        "tuning": analysis.tuning,
        "minFret": frets.iter().min().copied().unwrap_or(0),
        "maxFret": frets.iter().max().copied().unwrap_or(0),
        "medianFret": round1(median(&frets)),
        "notesAbove12": frets.iter().filter(|fret| **fret > 12).count(),
        "harmonicCount": analysis.notes.iter().filter(|note| note.harmonic).count(),
        "stringsUsed": strings_used,
        "handMovement": {
            "total": movement_total,
            "max": movement_max,
            "positions": positions.len(),
        },
        "densityPer10s": round1(density),
        "notesPerSecond": round2(if duration > 0.0 { analysis.notes.len() as f64 / duration } else { 0.0 }),
    }))
}

/// `review` : passages suspects, sans modifier le document.
pub fn review(args: &Arguments, workspace: &Workspace) -> Result<Value> {
    reject_unknown(args, &["dir"])?;
    let dir = workspace.resolve_dir(&required_string(args, "dir")?)?;
    let analysis = analyse(&dir)?;

    let mut tessiture: Vec<Value> = Vec::new();
    let mut density: Vec<Value> = Vec::new();
    let mut hands: Vec<Value> = Vec::new();
    let mut harmonics: Vec<Value> = Vec::new();

    for note in &analysis.notes {
        if note.fret < 0 || note.fret > MAX_FRET {
            tessiture.push(json!({
                "kind": "tessiture",
                "cell": note.cell,
                "string": note.string,
                "fret": note.fret,
                "detail": format!("frette {} hors de 0-{MAX_FRET}", note.fret),
            }));
        } else if !(PLAYABLE_LOW..=PLAYABLE_HIGH).contains(&note.pitch) {
            tessiture.push(json!({
                "kind": "tessiture",
                "cell": note.cell,
                "string": note.string,
                "fret": note.fret,
                "pitch": note.pitch,
                "detail": format!(
                    "hauteur MIDI {} hors tessiture de l'accordage ({PLAYABLE_LOW}-{PLAYABLE_HIGH})",
                    note.pitch
                ),
            }));
        }
    }

    let mut per_cell: BTreeMap<i64, usize> = BTreeMap::new();
    for note in &analysis.notes {
        *per_cell.entry(note.cell).or_insert(0) += 1;
    }
    for (cell, count) in &per_cell {
        if *count > MAX_NOTES_PER_CELL {
            density.push(json!({
                "kind": "densite",
                "cell": cell,
                "count": count,
                "detail": format!("{count} notes sur une case, {MAX_NOTES_PER_CELL} cordes disponibles"),
            }));
        }
    }
    // Un temps ne peut pas dépasser 12 notes par seconde locale, seuil déduit
    // du tempo autour de la case.
    let mut per_beat: BTreeMap<i64, usize> = BTreeMap::new();
    for note in &analysis.notes {
        *per_beat.entry(note.cell.div_euclid(4)).or_insert(0) += 1;
    }
    for (beat, count) in &per_beat {
        let tempo = analysis.grid.tempo_bpm(Some(beat * 4));
        if !(tempo.is_finite() && tempo > 0.0) {
            continue;
        }
        let allowed = (MAX_NOTES_PER_SECOND * 60.0 / tempo).round().max(1.0) as usize;
        if *count > allowed {
            density.push(json!({
                "kind": "densite",
                "cell": beat * 4,
                "count": count,
                "allowed": allowed,
                "bpm": round1(tempo),
                "detail": format!(
                    "{count} notes sur le temps {} ({} autorisées à {} BPM)",
                    beat + 1,
                    allowed,
                    round1(tempo)
                ),
            }));
        }
    }

    let positions: Vec<(i64, i32)> = hand_positions(&analysis.notes).into_iter().collect();
    for pair in positions.windows(2) {
        let shift = (pair[1].1 - pair[0].1).abs();
        if shift > MAX_HAND_SHIFT {
            hands.push(json!({
                "kind": "main",
                "fromCell": pair[0].0,
                "toCell": pair[1].0,
                "fromFret": pair[0].1,
                "toFret": pair[1].1,
                "shift": shift,
                "detail": format!(
                    "déplacement de main de {shift} cases entre les cases {} et {}",
                    pair[0].0,
                    pair[1].0
                ),
            }));
        }
    }

    for note in &analysis.notes {
        if !note.harmonic && HARMONIC_FRETS.contains(&note.fret) {
            harmonics.push(json!({
                "kind": "harmonique",
                "cell": note.cell,
                "string": note.string,
                "fret": note.fret,
                "detail": format!(
                    "frette {} : harmonique naturelle possible (harmonic: true)",
                    note.fret
                ),
            }));
        }
    }

    let total = tessiture.len() + density.len() + hands.len() + harmonics.len();
    let mut issues: Vec<&Value> = Vec::new();
    // Les dépassements de tessiture passent en premier : ce sont des erreurs.
    for group in [&tessiture, &density, &hands, &harmonics] {
        issues.extend(group.iter());
    }
    let reported: Vec<&Value> = issues.iter().take(MAX_REPORTED).copied().collect();

    Ok(json!({
        "dir": dir.display().to_string(),
        "noteCount": analysis.notes.len(),
        "issueCount": total,
        "counts": {
            "tessiture": tessiture.len(),
            "densite": density.len(),
            "main": hands.len(),
            "harmonique": harmonics.len(),
        },
        "truncated": total > reported.len(),
        "issues": reported,
    }))
}

fn round1(value: f64) -> f64 {
    (value * 10.0).round() / 10.0
}

fn round2(value: f64) -> f64 {
    (value * 100.0).round() / 100.0
}

/// Écrit un document prêt pour les outils (utilisé par les tests unitaires).
#[cfg(test)]
pub fn fixture(dir: &Path, notes: &[(i64, usize, i32, bool)]) -> Result<()> {
    use anyhow::Context as _;

    let tab = TabDocument {
        tuning: vec![40, 45, 50, 55, 59, 64],
        beats_per_bar: Some(4),
        cell_ms: Some(125.0),
        beats: None,
        notes: notes
            .iter()
            .map(
                |(cell, string, fret, harmonic)| auto_sheet_model::TabDocumentNote {
                    cell: *cell,
                    string: *string,
                    fret: *fret,
                    harmonic: *harmonic,
                },
            )
            .collect(),
    };
    std::fs::write(
        document::path(dir),
        serde_json::to_vec_pretty(&tab).context("fixture illisible")?,
    )?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn workspace() -> (Workspace, std::path::PathBuf) {
        static COUNTER: std::sync::atomic::AtomicUsize = std::sync::atomic::AtomicUsize::new(0);
        let id = COUNTER.fetch_add(1, std::sync::atomic::Ordering::Relaxed);
        let root =
            std::env::temp_dir().join(format!("auto-sheet-mcp-tab-{}-{id}", std::process::id()));
        std::fs::create_dir_all(&root).expect("dossier temporaire");
        let workspace = Workspace::new(&root).expect("racine");
        (workspace, root)
    }

    fn args(value: Value) -> Arguments {
        value.as_object().cloned().expect("objet JSON")
    }

    #[test]
    fn flags_hand_jumps_and_harmonic_candidates() {
        let (workspace, root) = workspace();
        fixture(
            &root,
            &[(0, 0, 3, false), (8, 1, 12, false), (8, 2, 30, false)],
        )
        .expect("fixture");
        let report = review(&args(json!({"dir": "."})), &workspace).expect("review");
        let counts = &report["counts"];
        assert_eq!(counts["main"], 1, "{report}");
        assert_eq!(counts["tessiture"], 1, "{report}");
        assert_eq!(counts["harmonique"], 1, "{report}");
        std::fs::remove_dir_all(&root).ok();
    }

    #[test]
    fn computes_medians_and_density() {
        let (workspace, root) = workspace();
        fixture(
            &root,
            &[(0, 0, 5, false), (4, 1, 7, false), (8, 2, 12, false)],
        )
        .expect("fixture");
        let report = stats(&args(json!({"dir": "."})), &workspace).expect("stats");
        assert_eq!(report["noteCount"], 3);
        assert_eq!(report["medianFret"], 7.0);
        assert_eq!(report["maxFret"], 12);
        assert_eq!(report["notesAbove12"], 0);
        assert_eq!(report["handMovement"]["total"], 7);
        assert!(report["densityPer10s"].as_f64().unwrap() > 0.0);
        std::fs::remove_dir_all(&root).ok();
    }

    #[test]
    fn refuses_to_move_onto_an_occupied_position() {
        let (workspace, root) = workspace();
        fixture(&root, &[(0, 0, 3, false), (4, 1, 5, false)]).expect("fixture");
        let error = move_note(
            &args(json!({
                "dir": ".", "from_cell": 0, "from_string": 0, "to_cell": 4, "to_string": 1
            })),
            &workspace,
        )
        .unwrap_err()
        .to_string();
        assert!(error.contains("déjà occupée"), "{error}");
        std::fs::remove_dir_all(&root).ok();
    }

    #[test]
    fn filters_read_results() {
        let (workspace, root) = workspace();
        fixture(
            &root,
            &[(0, 0, 0, false), (4, 1, 2, false), (8, 2, 4, false)],
        )
        .expect("fixture");
        let report = read(
            &args(json!({"dir": ".", "cell_start": 4, "cell_end": 8})),
            &workspace,
        )
        .expect("read");
        assert_eq!(report["count"], 2);
        assert_eq!(report["noteCount"], 3);
        std::fs::remove_dir_all(&root).ok();
    }
}

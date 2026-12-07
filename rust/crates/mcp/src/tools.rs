//! Contrat des outils MCP : schémas exposés par `tools/list` et exécution des
//! appels `tools/call`.
//!
//! Les outils qui délèguent au CLI (`chapters_list`, `generate`, `rerender`,
//! `render_tab`) lancent `auto-sheet-cli` sans shell. Les autres lisent ou
//! écrivent `tablature.json` directement.

use std::ffi::OsString;
use std::path::Path;

use anyhow::{bail, Context, Result};
use auto_sheet_model::Manifest;
use serde_json::{json, Map, Value};

use crate::args::{
    optional_bool, optional_int, optional_string, reject_unknown, required_string, Arguments,
};
use crate::cli::{Args, CliCommand};
use crate::document;
use crate::jsonrpc::RpcError;
use crate::tablature;
use crate::workspace::Workspace;

/// Noms des champs de sortie exportés par le CLI, par famille de format.
const EXPORTS: [(&str, &[&str]); 6] = [
    ("musicxml", &["partition.musicxml"]),
    ("musicxmlTablature", &["tablature.musicxml"]),
    ("pdf", &["tablature.pdf"]),
    ("svg", &["partition.svg", "tablature.svg"]),
    ("midi", &["transcription.mid", "lecture.mid"]),
    ("tablature", &["tablature.tab", "tablature.json"]),
];

/// Schémas des outils renvoyés par `tools/list`.
pub fn definitions() -> Vec<Value> {
    vec![
        json!({
            "name": "chapters_list",
            "description": "Liste les chapitres d'une vidéo YouTube via le CLI --chapters, sans rien transcrire.",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "url": {"type": "string", "description": "URL YouTube (http ou https)."}
                },
                "required": ["url"],
                "additionalProperties": false
            }
        }),
        json!({
            "name": "generate",
            "description": "Lance auto-sheet-cli sur une source (URL YouTube ou fichier audio) et renvoie le résumé du manifeste.",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "source": {"type": "string", "description": "URL YouTube ou chemin audio relatif à AUTO_SHEET_WORKSPACE."},
                    "out": {"type": "string", "description": "Dossier de sortie, relatif à AUTO_SHEET_WORKSPACE."},
                    "tuning": {"type": "string", "description": "Accordage 6 hauteurs grave -> aigu, ex. E2,A2,D3,G3,B3,E4."},
                    "chapter": {"type": "integer", "description": "Numéro de chapitre à transcrire (à partir de 1)."},
                    "fingering": {"type": "boolean", "description": "false pour le doigté glouton historique (--no-fingering)."}
                },
                "required": ["source", "out"],
                "additionalProperties": false
            }
        }),
        json!({
            "name": "rerender",
            "description": "Relance --rerender sur une génération existante (accordage, doigté, observations vidéo).",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "dir": {"type": "string", "description": "Dossier de génération."},
                    "tuning": {"type": "string", "description": "Nouvel accordage, ex. D2,A2,D3,A3,D4,F4."},
                    "fingering": {"type": "boolean", "description": "false pour désactiver l'optimisation du doigté."},
                    "observations": {"type": "string", "description": "Fichier JSON d'observations de main (fenêtres start_s/end_s/fret_median)."}
                },
                "required": ["dir"],
                "additionalProperties": false
            }
        }),
        json!({
            "name": "render_tab",
            "description": "Relance --render-tab : régénère tablature.tab, PDF, MIDI et MusicXML depuis tablature.json après édition.",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "dir": {"type": "string", "description": "Dossier de génération."}
                },
                "required": ["dir"],
                "additionalProperties": false
            }
        }),
        json!({
            "name": "tablature_read",
            "description": "Lit tablature.json et renvoie les notes, éventuellement filtrées.",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "dir": {"type": "string", "description": "Dossier de génération."},
                    "cell_start": {"type": "integer", "description": "Première case incluse."},
                    "cell_end": {"type": "integer", "description": "Dernière case incluse."},
                    "string": {"type": "integer", "description": "Corde à garder (0 = la plus grave, 5 = la plus aiguë)."},
                    "fret": {"type": "integer", "description": "Frette à garder."}
                },
                "required": ["dir"],
                "additionalProperties": false
            }
        }),
        json!({
            "name": "tablature_set_note",
            "description": "Ajoute ou remplace une note : frette 0-24, corde 0-5, case >= 0.",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "dir": {"type": "string", "description": "Dossier de génération."},
                    "cell": {"type": "integer", "minimum": 0, "description": "Case rythmique (double croche)."},
                    "string": {"type": "integer", "minimum": 0, "maximum": 5, "description": "Corde, 0 = la plus grave."},
                    "fret": {"type": "integer", "minimum": 0, "maximum": 24, "description": "Frette."},
                    "harmonic": {"type": "boolean", "description": "Marque la note comme harmonique."}
                },
                "required": ["dir", "cell", "string", "fret"],
                "additionalProperties": false
            }
        }),
        json!({
            "name": "tablature_remove_note",
            "description": "Supprime la note d'une case et d'une corde données.",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "dir": {"type": "string", "description": "Dossier de génération."},
                    "cell": {"type": "integer", "minimum": 0, "description": "Case rythmique."},
                    "string": {"type": "integer", "minimum": 0, "maximum": 5, "description": "Corde, 0 = la plus grave."}
                },
                "required": ["dir", "cell", "string"],
                "additionalProperties": false
            }
        }),
        json!({
            "name": "tablature_move_note",
            "description": "Déplace une note vers une autre case et corde (refus si la destination est occupée).",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "dir": {"type": "string", "description": "Dossier de génération."},
                    "from_cell": {"type": "integer", "minimum": 0, "description": "Case d'origine."},
                    "from_string": {"type": "integer", "minimum": 0, "maximum": 5, "description": "Corde d'origine."},
                    "to_cell": {"type": "integer", "minimum": 0, "description": "Case de destination."},
                    "to_string": {"type": "integer", "minimum": 0, "maximum": 5, "description": "Corde de destination."}
                },
                "required": ["dir", "from_cell", "from_string", "to_cell", "to_string"],
                "additionalProperties": false
            }
        }),
        json!({
            "name": "tablature_stats",
            "description": "Statistiques du document : nombre de notes, médiane et maximum de frette, notes > 12, déplacement de main, densité pour 10 s.",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "dir": {"type": "string", "description": "Dossier de génération."}
                },
                "required": ["dir"],
                "additionalProperties": false
            }
        }),
        json!({
            "name": "review",
            "description": "Signale les passages suspects : densité anormale vs tempo, écarts de main > 5 cases, notes hors tessiture, harmoniques candidates.",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "dir": {"type": "string", "description": "Dossier de génération."}
                },
                "required": ["dir"],
                "additionalProperties": false
            }
        }),
        json!({
            "name": "export",
            "description": "Liste les exports présents dans le dossier (MusicXML, MusicXML tablature, PDF, SVG, MIDI, tablature).",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "dir": {"type": "string", "description": "Dossier de génération."},
                    "format": {"type": "string", "description": "Filtre : musicxml, musicxmlTablature, pdf, svg, midi, tablature."}
                },
                "required": ["dir"],
                "additionalProperties": false
            }
        }),
    ]
}

/// Noms d'outils connus, dans l'ordre desservi par `tools/list`.
pub const NAMES: [&str; 11] = [
    "chapters_list",
    "generate",
    "rerender",
    "render_tab",
    "tablature_read",
    "tablature_set_note",
    "tablature_remove_note",
    "tablature_move_note",
    "tablature_stats",
    "review",
    "export",
];

/// Exécute un `tools/call`. Les erreurs d'outil deviennent un résultat
/// `isError`, seuls le contrat de l'appel et l'existence de l'outil sont des
/// erreurs JSON-RPC.
pub fn call(params: Option<&Value>, workspace: &Workspace) -> Result<Value, RpcError> {
    let params = params.and_then(Value::as_object).ok_or_else(|| {
        RpcError::invalid_params("params objet attendu avec les champs name et arguments")
    })?;
    let name = params
        .get("name")
        .and_then(Value::as_str)
        .ok_or_else(|| RpcError::invalid_params("params.name requis (chaîne)"))?;
    let arguments = match params.get("arguments") {
        None | Some(Value::Null) => Map::new(),
        Some(Value::Object(object)) => object.clone(),
        Some(_) => {
            return Err(RpcError::invalid_params(
                "params.arguments doit être un objet",
            ))
        }
    };
    if !NAMES.contains(&name) {
        return Err(RpcError::invalid_params(format!("outil inconnu : {name}")));
    }
    let outcome = match name {
        "chapters_list" => chapters_list(&arguments, workspace),
        "generate" => generate(&arguments, workspace),
        "rerender" => rerender(&arguments, workspace),
        "render_tab" => render_tab(&arguments, workspace),
        "tablature_read" => tablature::read(&arguments, workspace),
        "tablature_set_note" => tablature::set_note(&arguments, workspace),
        "tablature_remove_note" => tablature::remove_note(&arguments, workspace),
        "tablature_move_note" => tablature::move_note(&arguments, workspace),
        "tablature_stats" => tablature::stats(&arguments, workspace),
        "review" => tablature::review(&arguments, workspace),
        "export" => export(&arguments, workspace),
        _ => unreachable!("outil listé mais non desservi : {name}"),
    };
    Ok(match outcome {
        Ok(value) => json!({
            "content": [{"type": "text", "text": render_text(&value)}],
            "isError": false,
        }),
        Err(error) => json!({
            "content": [{"type": "text", "text": format!("erreur : {error:#}")}],
            "isError": true,
        }),
    })
}

fn render_text(value: &Value) -> String {
    match value {
        Value::String(text) => text.clone(),
        _ => serde_json::to_string_pretty(value).unwrap_or_else(|_| value.to_string()),
    }
}

fn is_url(source: &str) -> bool {
    source.starts_with("http://") || source.starts_with("https://")
}

/// `chapters_list` : chapitres d'une URL, sortie JSON du CLI.
fn chapters_list(args: &Arguments, _workspace: &Workspace) -> Result<Value> {
    reject_unknown(args, &["url"])?;
    let url = required_string(args, "url")?;
    if !is_url(&url) {
        bail!("url attendue (http ou https) : {url}");
    }
    let output = CliCommand::resolve().run(&Args::new().flag("--chapters").arg(&url).into_vec())?;
    let chapters: Value = serde_json::from_str(output.stdout.trim())
        .context("sortie du CLI illisible (tableau JSON attendu)")?;
    Ok(json!({
        "url": url,
        "chapters": chapters,
        "count": chapters.as_array().map(Vec::len).unwrap_or(0),
    }))
}

/// `generate` : génération complète, résumé du manifeste.
fn generate(args: &Arguments, workspace: &Workspace) -> Result<Value> {
    reject_unknown(args, &["source", "out", "tuning", "chapter", "fingering"])?;
    let source = required_string(args, "source")?;
    let out = required_string(args, "out")?;
    let tuning = optional_string(args, "tuning")?;
    let chapter = optional_int(args, "chapter")?;
    let fingering = optional_bool(args, "fingering")?;
    if let Some(chapter) = chapter {
        if chapter < 1 {
            bail!("chapter doit être supérieur ou égal à 1 (reçu {chapter})");
        }
        if !is_url(&source) {
            bail!("chapter ne s'applique qu'à une URL YouTube");
        }
    }
    let out_dir = workspace.resolve_output_dir(&out)?;
    // Une source locale doit rester dans l'espace de travail, une URL passe.
    let source_arg: OsString = if is_url(&source) {
        source.clone().into()
    } else {
        workspace.resolve(&source)?.into_os_string()
    };
    let cli_args = Args::new()
        .opt("--tuning", tuning.clone())
        .opt("--chapter", chapter.map(|value| value.to_string()))
        .flag_if(fingering == Some(false), "--no-fingering")
        .value("--out", out_dir.as_os_str().to_os_string())
        .arg(source_arg)
        .into_vec();
    CliCommand::resolve().run(&cli_args)?;
    manifest_summary(&out_dir)
}

/// `rerender` : recalcule une génération, résumé du manifeste.
fn rerender(args: &Arguments, workspace: &Workspace) -> Result<Value> {
    reject_unknown(args, &["dir", "tuning", "fingering", "observations"])?;
    let dir = workspace.resolve_dir(&required_string(args, "dir")?)?;
    let tuning = optional_string(args, "tuning")?;
    let fingering = optional_bool(args, "fingering")?;
    let observations = match optional_string(args, "observations")? {
        Some(path) => Some(workspace.resolve_file(&path)?),
        None => None,
    };
    let cli_args = Args::new()
        .flag("--rerender")
        .arg(dir.as_os_str().to_os_string())
        .opt("--tuning", tuning)
        .flag_if(fingering == Some(false), "--no-fingering")
        .opt(
            "--observations",
            observations.map(|path| path.into_os_string()),
        )
        .into_vec();
    CliCommand::resolve().run(&cli_args)?;
    manifest_summary(&dir)
}

/// `render_tab` : régénère les sorties depuis `tablature.json`.
fn render_tab(args: &Arguments, workspace: &Workspace) -> Result<Value> {
    reject_unknown(args, &["dir"])?;
    let dir = workspace.resolve_dir(&required_string(args, "dir")?)?;
    let cli_args = Args::new()
        .flag("--render-tab")
        .arg(dir.as_os_str().to_os_string())
        .into_vec();
    CliCommand::resolve().run(&cli_args)?;
    manifest_summary(&dir)
}

/// `export` : chemins des exports présents.
fn export(args: &Arguments, workspace: &Workspace) -> Result<Value> {
    reject_unknown(args, &["dir", "format"])?;
    let dir = workspace.resolve_dir(&required_string(args, "dir")?)?;
    let wanted = optional_string(args, "format")?;
    if let Some(format) = &wanted {
        if !EXPORTS.iter().any(|(key, _)| key == format) {
            let keys: Vec<&str> = EXPORTS.iter().map(|(key, _)| *key).collect();
            bail!("format inconnu : {format} (attendu : {})", keys.join(", "));
        }
    }
    let mut found = Map::new();
    for (key, names) in EXPORTS {
        if wanted.as_deref().is_some_and(|format| format != key) {
            continue;
        }
        let paths: Vec<String> = names
            .iter()
            .map(|name| dir.join(name))
            .filter(|path| path.is_file())
            .map(|path| path.display().to_string())
            .collect();
        if !paths.is_empty() {
            found.insert(key.to_string(), json!(paths));
        }
    }
    let manifest = dir.join(document::MANIFEST);
    Ok(json!({
        "dir": dir.display().to_string(),
        "exports": found,
        "count": found.keys().count(),
        "manifest": manifest.is_file().then(|| manifest.display().to_string()),
    }))
}

/// Résumé stable du manifeste, avec les chemins absolus des fichiers présents.
fn manifest_summary(dir: &Path) -> Result<Value> {
    let file = dir.join(document::MANIFEST);
    let data = std::fs::read(&file)
        .with_context(|| format!("manifeste introuvable : {}", file.display()))?;
    let manifest: Manifest = serde_json::from_slice(&data)
        .with_context(|| format!("manifeste illisible : {}", file.display()))?;
    let mut files = Map::new();
    let entries: [(&str, Option<&String>); 10] = [
        ("audio", manifest.files.audio.as_ref()),
        ("midi", Some(&manifest.files.midi)),
        ("playback", manifest.files.playback.as_ref()),
        ("musicxml", Some(&manifest.files.musicxml)),
        ("tab", Some(&manifest.files.tab)),
        ("svg", manifest.files.svg.as_ref()),
        ("tabPdf", manifest.files.tab_pdf.as_ref()),
        ("tabJson", manifest.files.tab_json.as_ref()),
        ("tabMusicxml", manifest.files.tab_musicxml.as_ref()),
        ("tabSvg", manifest.files.tab_svg.as_ref()),
    ];
    for (key, name) in entries {
        if let Some(name) = name {
            let path = dir.join(name);
            if path.is_file() {
                files.insert(key.to_string(), json!(path.display().to_string()));
            }
        }
    }
    Ok(json!({
        "dir": dir.display().to_string(),
        "title": manifest.title,
        "source": manifest.source,
        "noteCount": manifest.note_count,
        "bpm": manifest.bpm,
        "cellMs": manifest.cell_ms,
        "tuning": manifest.tuning,
        "beatsPerBar": manifest.beats_per_bar,
        "harmonicCount": manifest.harmonic_count,
        "files": files,
    }))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn definitions_expose_every_served_tool() {
        let defined: Vec<String> = definitions()
            .iter()
            .map(|tool| tool["name"].as_str().unwrap_or_default().to_string())
            .collect();
        assert_eq!(defined.len(), NAMES.len());
        for name in NAMES {
            assert!(
                defined.contains(&name.to_string()),
                "schéma manquant : {name}"
            );
        }
    }

    #[test]
    fn unknown_tool_is_an_invalid_params_error() {
        let params = json!({"name": "nope", "arguments": {}});
        let error = call(Some(&params), &Workspace::new(Path::new(".")).unwrap()).unwrap_err();
        assert_eq!(error.code, crate::jsonrpc::INVALID_PARAMS);
        assert!(error.message.contains("nope"), "{}", error.message);
    }

    #[test]
    fn rejects_a_non_object_arguments_value() {
        let params = json!({"name": "export", "arguments": 3});
        let error = call(Some(&params), &Workspace::new(Path::new(".")).unwrap()).unwrap_err();
        assert_eq!(error.code, crate::jsonrpc::INVALID_PARAMS);
    }

    #[test]
    fn detects_urls() {
        assert!(is_url("https://youtu.be/x"));
        assert!(!is_url("morceau.wav"));
    }
}

//! Boucle stdio du serveur MCP : une requête JSON par ligne, une réponse par
//! ligne, rien d'autre sur stdout (les journaux vont sur stderr).

use std::io::{BufRead, Write};

use anyhow::Result;

use crate::jsonrpc::{self, Request, RpcError};
use crate::tools;
use crate::workspace::Workspace;

/// Version de protocole annoncée quand le client n'en propose pas.
pub const DEFAULT_PROTOCOL_VERSION: &str = "2025-06-18";

/// Consignes renvoyées dans `initialize`.
const INSTRUCTIONS: &str = "Serveur local auto_sheet. Enchaînement typique : chapters_list pour \
repérer un chapitre, generate pour produire une génération, tablature_read puis tablature_stats \
ou review pour audit, tablature_set_note / remove_note / move_note pour corriger, render_tab puis \
export pour vérifier les sorties. Tous les chemins sont relatifs à AUTO_SHEET_WORKSPACE.";

/// Sert le protocole jusqu'à la fermeture de l'entrée standard.
pub fn serve<R: BufRead, W: Write>(
    mut input: R,
    mut output: W,
    workspace: &Workspace,
) -> Result<()> {
    let mut line = String::new();
    loop {
        line.clear();
        if input.read_line(&mut line)? == 0 {
            return Ok(());
        }
        let trimmed = line.trim();
        if trimmed.is_empty() {
            continue;
        }
        if let Some(response) = handle(trimmed, workspace) {
            writeln!(output, "{response}")?;
            output.flush()?;
        }
    }
}

/// Traite une ligne et renvoie la réponse à écrire, `None` pour une
/// notification.
pub fn handle(line: &str, workspace: &Workspace) -> Option<String> {
    match jsonrpc::decode(line) {
        Err(failure) => Some(jsonrpc::to_line(&jsonrpc::error_response(
            failure.id,
            &failure.error,
        ))),
        Ok(request) => {
            let id = request.id.clone();
            let notification = request.is_notification();
            match dispatch(&request, workspace) {
                Ok(result) => {
                    if notification {
                        None
                    } else {
                        Some(jsonrpc::to_line(&jsonrpc::response(id, result)))
                    }
                }
                Err(error) => {
                    if notification {
                        None
                    } else {
                        Some(jsonrpc::to_line(&jsonrpc::error_response(id, &error)))
                    }
                }
            }
        }
    }
}

fn dispatch(request: &Request, workspace: &Workspace) -> Result<serde_json::Value, RpcError> {
    match request.method.as_str() {
        "initialize" => Ok(initialize(request.params.as_ref())),
        "ping" => Ok(serde_json::json!({})),
        "tools/list" => Ok(serde_json::json!({ "tools": tools::definitions() })),
        "tools/call" => tools::call(request.params.as_ref(), workspace),
        "resources/list" => Ok(serde_json::json!({ "resources": [] })),
        "prompts/list" => Ok(serde_json::json!({ "prompts": [] })),
        other => Err(RpcError::method_not_found(other)),
    }
}

fn initialize(params: Option<&serde_json::Value>) -> serde_json::Value {
    let requested = params
        .and_then(|params| params.get("protocolVersion"))
        .and_then(serde_json::Value::as_str)
        .unwrap_or(DEFAULT_PROTOCOL_VERSION);
    serde_json::json!({
        "protocolVersion": requested,
        "capabilities": {
            "tools": {"listChanged": false},
        },
        "serverInfo": {
            "name": env!("CARGO_PKG_NAME"),
            "version": env!("CARGO_PKG_VERSION"),
        },
        "instructions": INSTRUCTIONS,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn workspace() -> Workspace {
        Workspace::new(std::path::Path::new(".")).expect("racine courante")
    }

    #[test]
    fn initialize_echoes_the_protocol_version() {
        let line = r#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2024-11-05","capabilities":{}}}"#;
        let response = handle(line, &workspace()).expect("réponse");
        let value: serde_json::Value = serde_json::from_str(&response).expect("JSON");
        assert_eq!(value["result"]["protocolVersion"], "2024-11-05");
        assert_eq!(value["result"]["serverInfo"]["name"], "auto-sheet-mcp");
        assert!(value["result"]["capabilities"]["tools"].is_object());
    }

    #[test]
    fn notifications_are_never_answered() {
        let line = r#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#;
        assert!(handle(line, &workspace()).is_none());
        // Une méthode inconnue notifiée ne produit pas non plus de réponse.
        let unknown = r#"{"jsonrpc":"2.0","method":"nope"}"#;
        assert!(handle(unknown, &workspace()).is_none());
    }

    #[test]
    fn unknown_methods_are_reported() {
        let line = r#"{"jsonrpc":"2.0","id":3,"method":"nope"}"#;
        let response = handle(line, &workspace()).expect("réponse d'erreur");
        assert!(response.contains("\"code\":-32601"), "{response}");
        assert!(response.contains("\"id\":3"), "{response}");
    }

    #[test]
    fn broken_lines_get_a_parse_error_with_null_id() {
        let response = handle("{oops", &workspace()).expect("réponse d'erreur");
        assert!(response.contains("\"code\":-32700"), "{response}");
        assert!(response.contains("\"id\":null"), "{response}");
    }

    #[test]
    fn tools_list_serves_the_contract() {
        let line = r#"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#;
        let response = handle(line, &workspace()).expect("réponse");
        let value: serde_json::Value = serde_json::from_str(&response).expect("JSON");
        let tools = value["result"]["tools"]
            .as_array()
            .expect("tableau d'outils");
        assert_eq!(tools.len(), tools::NAMES.len());
    }
}

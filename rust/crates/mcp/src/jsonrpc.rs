//! Encodage et décodage JSON-RPC 2.0 pour MCP.

use std::fmt;

use serde_json::{json, Value};

pub const PARSE_ERROR: i64 = -32700;
pub const INVALID_REQUEST: i64 = -32600;
pub const METHOD_NOT_FOUND: i64 = -32601;
pub const INVALID_PARAMS: i64 = -32602;
pub const INTERNAL_ERROR: i64 = -32603;

/// Erreur JSON-RPC prête à être sérialisée.
#[derive(Debug, Clone, PartialEq)]
pub struct RpcError {
    pub code: i64,
    pub message: String,
}

impl RpcError {
    pub fn new(code: i64, message: impl Into<String>) -> Self {
        Self {
            code,
            message: message.into(),
        }
    }

    pub fn invalid_params(message: impl Into<String>) -> Self {
        Self::new(INVALID_PARAMS, message)
    }

    pub fn invalid_request(message: impl Into<String>) -> Self {
        Self::new(INVALID_REQUEST, message)
    }

    pub fn method_not_found(method: &str) -> Self {
        Self::new(METHOD_NOT_FOUND, format!("méthode inconnue : {method}"))
    }
}

impl fmt::Display for RpcError {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(formatter, "{} ({})", self.message, self.code)
    }
}

/// Requête acceptée par le serveur.
#[derive(Debug, Clone)]
pub struct Request {
    /// `None` pour une notification : aucune réponse ne doit être écrite.
    pub id: Option<Value>,
    pub method: String,
    pub params: Option<Value>,
}

impl Request {
    pub fn is_notification(&self) -> bool {
        self.id.is_none()
    }
}

/// Message entrant refusé, avec l'identifiant à renvoyer s'il était présent.
#[derive(Debug, Clone)]
pub struct Failure {
    pub id: Option<Value>,
    pub error: RpcError,
}

/// Décode une ligne JSON-RPC.
pub fn decode(line: &str) -> Result<Request, Failure> {
    let raw = line.trim();
    if raw.is_empty() {
        return Err(Failure {
            id: None,
            error: RpcError::invalid_request("ligne vide"),
        });
    }
    let value: Value = serde_json::from_str(raw).map_err(|error| Failure {
        id: None,
        error: RpcError::new(PARSE_ERROR, format!("JSON illisible : {error}")),
    })?;
    let Some(object) = value.as_object() else {
        return Err(Failure {
            id: None,
            error: RpcError::invalid_request("objet JSON-RPC attendu"),
        });
    };
    let id = object.get("id").cloned();
    if let Some(version) = object.get("jsonrpc") {
        if version.as_str() != Some("2.0") {
            return Err(Failure {
                id,
                error: RpcError::invalid_request("jsonrpc doit valoir \"2.0\""),
            });
        }
    }
    let Some(method) = object.get("method").and_then(Value::as_str) else {
        return Err(Failure {
            id,
            error: RpcError::invalid_request("method manquante ou non chaîne"),
        });
    };
    let params = match object.get("params") {
        None | Some(Value::Null) => None,
        Some(value) if value.is_object() || value.is_array() => Some(value.clone()),
        Some(_) => {
            return Err(Failure {
                id,
                error: RpcError::invalid_request("params doit être un objet ou un tableau"),
            })
        }
    };
    Ok(Request {
        id,
        method: method.to_string(),
        params,
    })
}

/// Réponse de succès.
pub fn response(id: Option<Value>, result: Value) -> Value {
    json!({
        "jsonrpc": "2.0",
        "id": id.unwrap_or(Value::Null),
        "result": result,
    })
}

/// Réponse d'erreur.
pub fn error_response(id: Option<Value>, error: &RpcError) -> Value {
    json!({
        "jsonrpc": "2.0",
        "id": id.unwrap_or(Value::Null),
        "error": {
            "code": error.code,
            "message": error.message,
        },
    })
}

/// Sérialise une réponse sur une seule ligne, comme attendu en stdio.
pub fn to_line(value: &Value) -> String {
    serde_json::to_string(value).unwrap_or_else(|error| {
        format!(
            r#"{{"jsonrpc":"2.0","id":null,"error":{{"code":{INTERNAL_ERROR},"message":"sérialisation impossible : {}"}}}}"#,
            error.to_string().replace('"', "'")
        )
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn decodes_a_request_with_params() {
        let request = decode(r#"{"jsonrpc":"2.0","id":7,"method":"tools/list","params":{}}"#)
            .expect("requête valide");
        assert_eq!(request.method, "tools/list");
        assert_eq!(request.id, Some(json!(7)));
        assert!(!request.is_notification());
    }

    #[test]
    fn decodes_a_notification() {
        let request = decode(r#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#)
            .expect("notification valide");
        assert!(request.is_notification());
    }

    #[test]
    fn rejects_broken_json() {
        let failure = decode("{").expect_err("JSON invalide");
        assert_eq!(failure.error.code, PARSE_ERROR);
        assert_eq!(failure.id, None);
    }

    #[test]
    fn rejects_a_wrong_version_and_missing_method() {
        let version = decode(r#"{"jsonrpc":"1.0","id":1,"method":"ping"}"#).unwrap_err();
        assert_eq!(version.error.code, INVALID_REQUEST);
        assert_eq!(version.id, Some(json!(1)));
        let method = decode(r#"{"jsonrpc":"2.0","id":2}"#).unwrap_err();
        assert_eq!(method.error.code, INVALID_REQUEST);
    }

    #[test]
    fn rejects_scalar_params_and_arrays() {
        assert_eq!(
            decode(r#"{"jsonrpc":"2.0","id":1,"method":"ping","params":3}"#)
                .unwrap_err()
                .error
                .code,
            INVALID_REQUEST
        );
        assert_eq!(decode("[1,2]").unwrap_err().error.code, INVALID_REQUEST);
    }

    #[test]
    fn serializes_responses_on_one_line() {
        let line = to_line(&response(Some(json!("a")), json!({"ok": true})));
        assert!(!line.contains('\n'));
        assert!(line.contains("\"id\":\"a\""));
        let error = to_line(&error_response(None, &RpcError::method_not_found("x")));
        assert!(error.contains("-32601"));
    }
}

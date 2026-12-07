//! Extraction des arguments d'un appel `tools/call`.
//!
//! Les clients MCP envoient parfois un entier en flottant ou en chaîne : les
//! conversions restent tolérantes, les noms inconnus sont refusés pour éviter
//! les fautes de frappe silencieuses.

use anyhow::{bail, Context, Result};
use serde_json::{Map, Value};

pub type Arguments = Map<String, Value>;

/// Refuse un argument qui n'est pas dans le schéma de l'outil.
pub fn reject_unknown(args: &Arguments, allowed: &[&str]) -> Result<()> {
    let mut unknown: Vec<&str> = args
        .keys()
        .map(String::as_str)
        .filter(|key| !allowed.contains(key))
        .collect();
    if unknown.is_empty() {
        return Ok(());
    }
    unknown.sort_unstable();
    bail!(
        "argument inconnu : {} (attendu : {})",
        unknown.join(", "),
        allowed.join(", ")
    );
}

pub fn required_string(args: &Arguments, name: &str) -> Result<String> {
    match args.get(name) {
        Some(Value::String(value)) if !value.trim().is_empty() => Ok(value.trim().to_string()),
        Some(Value::String(_)) | None => bail!("argument « {name} » requis (chaîne non vide)"),
        Some(_) => bail!("argument « {name} » : chaîne attendue"),
    }
}

pub fn optional_string(args: &Arguments, name: &str) -> Result<Option<String>> {
    match args.get(name) {
        None | Some(Value::Null) => Ok(None),
        Some(Value::String(value)) if value.trim().is_empty() => Ok(None),
        Some(Value::String(value)) => Ok(Some(value.trim().to_string())),
        Some(_) => bail!("argument « {name} » : chaîne attendue"),
    }
}

pub fn required_int(args: &Arguments, name: &str) -> Result<i64> {
    match args.get(name) {
        None | Some(Value::Null) => bail!("argument « {name} » requis (entier)"),
        Some(value) => {
            as_int(value).with_context(|| format!("argument « {name} » : entier attendu"))
        }
    }
}

pub fn optional_int(args: &Arguments, name: &str) -> Result<Option<i64>> {
    match args.get(name) {
        None | Some(Value::Null) => Ok(None),
        Some(value) => {
            Ok(Some(as_int(value).with_context(|| {
                format!("argument « {name} » : entier attendu")
            })?))
        }
    }
}

pub fn optional_bool(args: &Arguments, name: &str) -> Result<Option<bool>> {
    match args.get(name) {
        None | Some(Value::Null) => Ok(None),
        Some(Value::Bool(value)) => Ok(Some(*value)),
        Some(Value::String(value)) => match value.trim().to_ascii_lowercase().as_str() {
            "true" | "1" | "oui" => Ok(Some(true)),
            "false" | "0" | "non" => Ok(Some(false)),
            _ => bail!("argument « {name} » : booléen attendu"),
        },
        Some(_) => bail!("argument « {name} » : booléen attendu"),
    }
}

fn as_int(value: &Value) -> Option<i64> {
    if let Some(value) = value.as_i64() {
        return Some(value);
    }
    if let Some(value) = value.as_f64() {
        if value.fract() == 0.0 && value.abs() < 9.0e15 {
            return Some(value as i64);
        }
        return None;
    }
    value
        .as_str()
        .and_then(|text| text.trim().parse::<i64>().ok())
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    fn arguments(value: Value) -> Arguments {
        value.as_object().cloned().expect("objet JSON")
    }

    #[test]
    fn coerces_numbers_and_numeric_strings() {
        let args = arguments(json!({"cell": 4.0, "string": "2", "harmonic": "oui"}));
        assert_eq!(required_int(&args, "cell").unwrap(), 4);
        assert_eq!(required_int(&args, "string").unwrap(), 2);
        assert_eq!(optional_bool(&args, "harmonic").unwrap(), Some(true));
    }

    #[test]
    fn rejects_missing_and_unknown_arguments() {
        let args = arguments(json!({"dir": "sortie", "cel": 3}));
        assert!(required_int(&args, "cell").is_err());
        let error = reject_unknown(&args, &["dir", "cell"])
            .unwrap_err()
            .to_string();
        assert!(error.contains("cel"), "{error}");
        assert!(required_string(&args, "dir").is_ok());
    }
}

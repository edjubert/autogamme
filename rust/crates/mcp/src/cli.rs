//! Résolution et exécution du CLI `auto-sheet-cli`.
//!
//! Aucune commande shell : le binaire est lancé directement avec une liste
//! d'arguments, sans passer par `/bin/sh`.

use std::ffi::OsString;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};

use anyhow::{bail, Context, Result};

/// D'où vient le binaire utilisé, pour le diagnostic.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Origin {
    /// `AUTO_SHEET_CLI`.
    Env,
    /// `../../target/release/auto-sheet-cli` relatif au crate.
    LocalBuild,
    /// Recherche dans le `PATH`.
    Path,
}

/// Chemin (ou nom) du CLI à lancer.
#[derive(Debug, Clone)]
pub struct CliCommand {
    program: PathBuf,
    origin: Origin,
}

impl CliCommand {
    /// `AUTO_SHEET_CLI`, puis le build local, puis le `PATH`.
    pub fn resolve() -> Self {
        if let Some(value) = std::env::var_os("AUTO_SHEET_CLI") {
            if !value.is_empty() {
                return Self {
                    program: PathBuf::from(value),
                    origin: Origin::Env,
                };
            }
        }
        let local =
            Path::new(env!("CARGO_MANIFEST_DIR")).join("../../target/release/auto-sheet-cli");
        if local.is_file() {
            return Self {
                program: local,
                origin: Origin::LocalBuild,
            };
        }
        Self {
            program: PathBuf::from("auto-sheet-cli"),
            origin: Origin::Path,
        }
    }

    pub fn program(&self) -> &Path {
        &self.program
    }

    pub fn origin(&self) -> Origin {
        self.origin
    }

    /// Lance le CLI et renvoie sa sortie, ou une erreur contenant sa sortie
    /// d'erreur pour que le client MCP voie la cause.
    pub fn run(&self, args: &[OsString]) -> Result<CliOutput> {
        let output = Command::new(&self.program)
            .args(args)
            .stdin(Stdio::null())
            .output()
            .with_context(|| {
                format!(
                    "auto-sheet-cli introuvable ou non exécutable : {} (définir AUTO_SHEET_CLI)",
                    self.program.display()
                )
            })?;
        let stdout = String::from_utf8_lossy(&output.stdout).to_string();
        let stderr = String::from_utf8_lossy(&output.stderr).to_string();
        if !output.status.success() {
            bail!(
                "auto-sheet-cli a échoué ({} ) : {}",
                output.status,
                tail(&stderr, 1200)
            );
        }
        Ok(CliOutput { stdout, stderr })
    }
}

/// Sortie d'une exécution réussie.
#[derive(Debug, Clone)]
pub struct CliOutput {
    pub stdout: String,
    pub stderr: String,
}

/// Derniers caractères d'un texte, pour les messages d'erreur.
fn tail(text: &str, limit: usize) -> String {
    let trimmed = text.trim();
    let count = trimmed.chars().count();
    if count <= limit {
        return trimmed.to_string();
    }
    trimmed.chars().skip(count - limit).collect()
}

/// Construit une liste d'arguments à partir de mots et de valeurs optionnelles.
#[derive(Debug, Default)]
pub struct Args(Vec<OsString>);

impl Args {
    pub fn new() -> Self {
        Self(Vec::new())
    }

    pub fn flag(mut self, flag: &str) -> Self {
        self.0.push(OsString::from(flag));
        self
    }

    pub fn flag_if(mut self, condition: bool, flag: &str) -> Self {
        if condition {
            self.0.push(OsString::from(flag));
        }
        self
    }

    pub fn value(mut self, flag: &str, value: impl Into<OsString>) -> Self {
        self.0.push(OsString::from(flag));
        self.0.push(value.into());
        self
    }

    pub fn opt(mut self, flag: &str, value: Option<impl Into<OsString>>) -> Self {
        if let Some(value) = value {
            self.0.push(OsString::from(flag));
            self.0.push(value.into());
        }
        self
    }

    pub fn arg(mut self, value: impl Into<OsString>) -> Self {
        self.0.push(value.into());
        self
    }

    pub fn into_vec(self) -> Vec<OsString> {
        self.0
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn builds_argument_lists_without_a_shell() {
        let args = Args::new()
            .flag("--rerender")
            .arg("sortie")
            .opt("--tuning", Some("E2,A2,D3,G3,B3,E4"))
            .opt("--observations", None::<&str>)
            .flag_if(true, "--no-fingering")
            .flag_if(false, "--detect-harmonics")
            .into_vec();
        let rendered: Vec<String> = args
            .iter()
            .map(|value| value.to_string_lossy().to_string())
            .collect();
        assert_eq!(
            rendered,
            vec![
                "--rerender",
                "sortie",
                "--tuning",
                "E2,A2,D3,G3,B3,E4",
                "--no-fingering"
            ]
        );
    }

    #[test]
    fn resolves_something_even_without_environment() {
        let command = CliCommand::resolve();
        assert!(!command.program().as_os_str().is_empty());
    }

    #[test]
    fn tail_keeps_the_end_of_a_message() {
        assert_eq!(tail("abcdef", 3), "def");
        assert_eq!(tail("abc", 10), "abc");
    }
}

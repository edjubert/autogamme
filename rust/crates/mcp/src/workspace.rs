//! Bac à sable des chemins : tout accès fichier des outils reste sous
//! `AUTO_SHEET_WORKSPACE` (ou le dossier courant à défaut).
//!
//! Les chemins reçus du client sont relatifs à cette racine, ou absolus. Dans
//! les deux cas ils sont canonicalisés avant vérification : une traversée
//! (`..`), un lien symbolique ou un chemin absolu hors racine sont refusés.

use std::path::{Path, PathBuf};

use anyhow::{bail, Context, Result};

/// Racine autorisée pour les lectures et écritures des outils.
#[derive(Debug, Clone)]
pub struct Workspace {
    root: PathBuf,
}

impl Workspace {
    /// Racine issue de `AUTO_SHEET_WORKSPACE`, sinon le dossier courant.
    pub fn from_env() -> Result<Self> {
        match std::env::var_os("AUTO_SHEET_WORKSPACE") {
            Some(value) if !value.is_empty() => Self::new(Path::new(&value)),
            _ => {
                let current = std::env::current_dir().context("dossier courant illisible")?;
                Self::new(&current)
            }
        }
    }

    pub fn new(path: &Path) -> Result<Self> {
        let root = path
            .canonicalize()
            .with_context(|| format!("racine de travail introuvable : {}", path.display()))?;
        if !root.is_dir() {
            bail!("racine de travail non répertoire : {}", root.display());
        }
        Ok(Self { root })
    }

    pub fn root(&self) -> &Path {
        &self.root
    }

    /// Chemin existant (fichier ou dossier), canonicalisé et vérifié.
    pub fn resolve(&self, input: &str) -> Result<PathBuf> {
        let joined = self.join(input)?;
        let canonical = joined
            .canonicalize()
            .with_context(|| format!("chemin introuvable : {input}"))?;
        self.ensure_inside(&canonical)?;
        Ok(canonical)
    }

    /// Dossier existant.
    pub fn resolve_dir(&self, input: &str) -> Result<PathBuf> {
        let path = self.resolve(input)?;
        if !path.is_dir() {
            bail!("dossier attendu : {}", path.display());
        }
        Ok(path)
    }

    /// Fichier existant.
    pub fn resolve_file(&self, input: &str) -> Result<PathBuf> {
        let path = self.resolve(input)?;
        if !path.is_file() {
            bail!("fichier attendu : {}", path.display());
        }
        Ok(path)
    }

    /// Dossier de sortie, créé au besoin.
    pub fn resolve_output_dir(&self, input: &str) -> Result<PathBuf> {
        let joined = self.join(input)?;
        if joined.exists() {
            let canonical = joined
                .canonicalize()
                .with_context(|| format!("chemin illisible : {input}"))?;
            self.ensure_inside(&canonical)?;
            if !canonical.is_dir() {
                bail!("dossier attendu : {}", canonical.display());
            }
            return Ok(canonical);
        }
        // Vérifie l'ancêtre existant avant toute création, pour ne jamais créer
        // un dossier hors de la racine.
        let ancestor = deepest_existing(&joined)?;
        self.ensure_inside(&ancestor)?;
        std::fs::create_dir_all(&joined)
            .with_context(|| format!("création impossible : {}", joined.display()))?;
        let canonical = joined
            .canonicalize()
            .with_context(|| format!("chemin illisible : {input}"))?;
        self.ensure_inside(&canonical)?;
        Ok(canonical)
    }

    fn join(&self, input: &str) -> Result<PathBuf> {
        let trimmed = input.trim();
        if trimmed.is_empty() {
            bail!("chemin vide");
        }
        if trimmed.contains('\0') {
            bail!("chemin invalide (octet nul)");
        }
        let path = Path::new(trimmed);
        Ok(if path.is_absolute() {
            path.to_path_buf()
        } else {
            self.root.join(path)
        })
    }

    fn ensure_inside(&self, path: &Path) -> Result<()> {
        if path.starts_with(&self.root) {
            return Ok(());
        }
        bail!(
            "chemin refusé, hors de l'espace de travail {} : {}",
            self.root.display(),
            path.display()
        )
    }
}

/// Plus proche ancêtre existant, canonicalisé.
fn deepest_existing(path: &Path) -> Result<PathBuf> {
    let mut current = path.to_path_buf();
    loop {
        if current.exists() {
            return current
                .canonicalize()
                .with_context(|| format!("chemin illisible : {}", current.display()));
        }
        current = current
            .parent()
            .map(Path::to_path_buf)
            .context("aucun ancêtre existant")?;
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn temp_root() -> PathBuf {
        static COUNTER: std::sync::atomic::AtomicUsize = std::sync::atomic::AtomicUsize::new(0);
        let id = COUNTER.fetch_add(1, std::sync::atomic::Ordering::Relaxed);
        let path =
            std::env::temp_dir().join(format!("auto-sheet-mcp-ws-{}-{id}", std::process::id()));
        std::fs::create_dir_all(&path).expect("dossier temporaire");
        path.canonicalize().expect("canonicalisation")
    }

    #[test]
    fn resolves_relative_paths_inside_the_root() {
        let root = temp_root();
        std::fs::write(root.join("note.txt"), b"x").expect("écriture");
        let workspace = Workspace::new(&root).expect("racine");
        let resolved = workspace.resolve("note.txt").expect("résolution");
        assert_eq!(resolved, root.join("note.txt"));
        std::fs::remove_dir_all(&root).ok();
    }

    #[test]
    fn refuses_traversal_and_absolute_escape() {
        let root = temp_root();
        let workspace = Workspace::new(&root).expect("racine");
        let traversal = workspace.resolve("../").unwrap_err().to_string();
        assert!(traversal.contains("hors de l'espace"), "{traversal}");
        let absolute = workspace.resolve("/etc").unwrap_err().to_string();
        assert!(absolute.contains("hors de l'espace"), "{absolute}");
        std::fs::remove_dir_all(&root).ok();
    }

    #[test]
    fn creates_output_directories_but_never_outside() {
        let root = temp_root();
        let workspace = Workspace::new(&root).expect("racine");
        let created = workspace.resolve_output_dir("sortie/a").expect("création");
        assert!(created.is_dir());
        assert!(workspace.resolve_output_dir("../evasion").is_err());
        assert!(!root.parent().expect("parent").join("evasion").exists());
        std::fs::remove_dir_all(&root).ok();
    }
}

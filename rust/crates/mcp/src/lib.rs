//! Serveur MCP local pour piloter auto_sheet depuis un client IA.
//!
//! JSON-RPC 2.0 sur stdio (une requête par ligne) : `initialize`, `tools/list`
//! et `tools/call`. Les outils délèguent la génération au binaire
//! `auto-sheet-cli` et éditent `tablature.json` en direct.
//!
//! Accès fichiers limité à `AUTO_SHEET_WORKSPACE` (ou au dossier courant),
//! chemins canonicalisés puis vérifiés. Aucune commande shell arbitraire.

pub mod args;
pub mod cli;
pub mod document;
pub mod jsonrpc;
pub mod server;
pub mod tablature;
pub mod tools;
pub mod workspace;

pub use workspace::Workspace;

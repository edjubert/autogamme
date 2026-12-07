//! Entrée du serveur MCP : résout l'espace de travail puis sert stdio.

use std::io::{self, BufWriter};
use std::process::ExitCode;

use autogamme_mcp::{server, Workspace};

fn main() -> ExitCode {
    let workspace = match Workspace::from_env() {
        Ok(workspace) => workspace,
        Err(error) => {
            eprintln!("autogamme-mcp : {error:#}");
            return ExitCode::FAILURE;
        }
    };
    let stdin = io::stdin().lock();
    let stdout = BufWriter::new(io::stdout().lock());
    match server::serve(stdin, stdout, &workspace) {
        Ok(()) => ExitCode::SUCCESS,
        Err(error) => {
            eprintln!("autogamme-mcp : {error:#}");
            ExitCode::FAILURE
        }
    }
}

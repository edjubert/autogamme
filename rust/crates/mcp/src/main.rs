//! Entrée du serveur MCP : résout l'espace de travail puis sert stdio.

use std::io::{self, BufWriter};
use std::process::ExitCode;

use auto_sheet_mcp::{server, Workspace};

fn main() -> ExitCode {
    let workspace = match Workspace::from_env() {
        Ok(workspace) => workspace,
        Err(error) => {
            eprintln!("auto-sheet-mcp : {error:#}");
            return ExitCode::FAILURE;
        }
    };
    let stdin = io::stdin().lock();
    let stdout = BufWriter::new(io::stdout().lock());
    match server::serve(stdin, stdout, &workspace) {
        Ok(()) => ExitCode::SUCCESS,
        Err(error) => {
            eprintln!("auto-sheet-mcp : {error:#}");
            ExitCode::FAILURE
        }
    }
}

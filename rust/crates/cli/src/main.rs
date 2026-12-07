//! CLI auto_sheet : génération, rerender et rendu depuis tablature.json.
//!
//! Options attendues (mêmes noms que le moteur Python) :
//!   auto_sheet <source> [--out DIR] [--title T] [--tuning D2,A2,...]
//!                         [--detect-harmonics]
//!   auto_sheet --rerender DIR [--tuning ...] [--detect-harmonics]
//!   auto_sheet --render-tab DIR
//! Sorties : audio, transcription.mid, lecture.mid, partition.musicxml,
//! partition.svg (via le binaire verovio si présent), tablature.tab,
//! tablature.pdf, tablature.json, manifest.json.

use anyhow::Result;
use clap::Parser;

#[derive(Parser, Debug)]
#[command(name = "auto_sheet", version, about = "Transcription guitare -> partition et tablature")]
struct Cli {
    /// URL YouTube ou chemin d'un fichier audio local
    source: Option<String>,
    /// Dossier de sortie
    #[arg(long, default_value = "output")]
    out: std::path::PathBuf,
    /// Titre à utiliser dans le manifeste et la partition
    #[arg(long)]
    title: Option<String>,
    /// Accordage, 6 hauteurs grave -> aigu (ex. D2,A2,D3,A3,D4,F4)
    #[arg(long)]
    tuning: Option<String>,
    /// Régénère une génération existante avec le nouvel accordage
    #[arg(long)]
    rerender: Option<std::path::PathBuf>,
    /// Régénère tablature, PDF et MIDI depuis tablature.json
    #[arg(long)]
    render_tab: Option<std::path::PathBuf>,
    /// Marque les notes au spectre quasi harmonique (◇)
    #[arg(long)]
    detect_harmonics: bool,
}

fn main() -> Result<()> {
    let _cli = Cli::parse();
    todo!("orchestration : voir src/auto_sheet/cli.py")
}

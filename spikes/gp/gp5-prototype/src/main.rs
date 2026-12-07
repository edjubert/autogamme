//! Prototype : écrire un fichier Guitar Pro 5 depuis `tablature.json`, puis le relire.
//!
//! Usage :
//!     gp5_prototype <tablature.json> <sortie.gp5> [--title <titre>]
//!
//! Sortie : résumé du fichier produit, puis vérification du round-trip
//! (accordage, métrique, tempo, mesures, notes) avec code de sortie non nul
//! en cas d'écart.

mod gp5;
mod tabdoc;

use std::process::ExitCode;

use anyhow::Result;
use tabdoc::TabDocument;

fn main() -> ExitCode {
    match run() {
        Ok(()) => ExitCode::SUCCESS,
        Err(error) => {
            eprintln!("erreur : {error:#}");
            ExitCode::FAILURE
        }
    }
}

fn run() -> Result<()> {
    let mut args = std::env::args().skip(1);
    let input = match args.next() {
        Some(value) => value,
        None => {
            anyhow::bail!("usage : gp5_prototype <tablature.json> <sortie.gp5> [--title <titre>]")
        }
    };
    let output = match args.next() {
        Some(value) => value,
        None => {
            anyhow::bail!("usage : gp5_prototype <tablature.json> <sortie.gp5> [--title <titre>]")
        }
    };
    let mut title = None;
    while let Some(flag) = args.next() {
        match flag.as_str() {
            "--title" => title = args.next(),
            other => anyhow::bail!("argument inconnu : {other}"),
        }
    }

    let doc = TabDocument::load(&input)?;
    let title = title.unwrap_or_else(|| {
        std::path::Path::new(&input)
            .file_stem()
            .map(|stem| stem.to_string_lossy().to_string())
            .unwrap_or_else(|| "auto_sheet".to_owned())
    });

    let song = gp5::build_song(&doc, &title);
    let bytes = gp5::write_gp5(&song, &output)?;
    let version = gp5::check_header(&bytes)?;

    println!("fichier     : {output}");
    println!("octets      : {}", bytes.len());
    println!("version     : {version}");
    println!("titre       : {title}");
    println!("tempo       : {} BPM", doc.bpm().round() as i16);
    println!("métrique    : {}/4", doc.beats_per_bar());
    println!("mesures     : {}", doc.bar_count());
    println!("notes       : {}", doc.notes.len());
    if doc.beats.is_some() {
        println!("grille      : irrégulière dans le document, quantifiée sur la double croche");
    }

    let trip = gp5::read_back(&bytes, doc.cells_per_bar())?;
    println!(
        "relu        : {} mesures, {} notes",
        trip.bar_count,
        trip.notes.len()
    );
    println!(
        "relu détails: accordage {:?}, tempo {}, piste {:?}",
        trip.tuning, trip.tempo, trip.track_name
    );

    let problems = gp5::check(&doc, &trip);
    if problems.is_empty() {
        println!("round-trip  : OK");
        Ok(())
    } else {
        for problem in &problems {
            eprintln!("round-trip  : {problem}");
        }
        anyhow::bail!("{} écart(s) après relecture", problems.len())
    }
}

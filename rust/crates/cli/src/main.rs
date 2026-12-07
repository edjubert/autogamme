//! CLI auto_sheet : génération, chapitres YouTube, rerender et rendu depuis tablature.json.

mod chapters;
mod gp;
mod gp_export;
mod thumbnails;

use std::collections::BTreeMap;
use std::fs;
use std::path::{Path, PathBuf};
use std::process::{Child, Command};
use std::thread;
use std::time::{Duration, Instant};

use anyhow::{bail, Context, Result};
use auto_sheet_audio::analyse_rhythm;
use auto_sheet_fingering::HandObservation;
use auto_sheet_model::{
    read_midi, Grid, Manifest, ManifestFiles, MidiNote, TabDocument, TabDocumentNote, TabNote,
    Tuning, STANDARD_TUNING,
};
use auto_sheet_tab::extract_notes;
use clap::Parser;
use serde_json::Value;

use chapters::Chapter;

const SAMPLE_RATE: u32 = 22050;
const PRODUCT_NAMES: [&str; 9] = [
    "transcription.mid",
    "lecture.mid",
    "partition.musicxml",
    "tablature.tab",
    "partition.svg",
    "tablature.pdf",
    "tablature.json",
    "manifest.json",
    "audio.wav",
];

#[derive(Parser, Debug)]
#[command(name = "auto_sheet", version, about = "Transcription guitare -> partition et tablature")]
struct Cli {
    /// URL YouTube ou chemin d'un fichier audio local
    source: Option<String>,
    /// Dossier de sortie
    #[arg(long, default_value = "output")]
    out: PathBuf,
    /// Titre à utiliser dans le manifeste et la partition
    #[arg(long)]
    title: Option<String>,
    /// Accordage, 6 hauteurs grave -> aigu (ex. D2,A2,D3,A3,D4,F4)
    #[arg(long)]
    tuning: Option<String>,
    /// Régénère une génération existante avec le nouvel accordage
    #[arg(long)]
    rerender: Option<PathBuf>,
    /// Régénère tablature, PDF et MIDI depuis tablature.json
    #[arg(long)]
    render_tab: Option<PathBuf>,
    /// Marque les notes au spectre quasi harmonique (non porté en Rust)
    #[arg(long)]
    detect_harmonics: bool,
    /// Désactive l'optimisation du doigté (frette la plus basse, historique)
    #[arg(long)]
    no_fingering: bool,
    /// Fenêtres de position de main (observations vidéo, JSON) pour contraindre le doigté
    #[arg(long)]
    observations: Option<PathBuf>,
    /// Crée une archive .autosheet (zip) d'une génération existante
    #[arg(long, value_name = "DIR")]
    bundle: Option<PathBuf>,
    /// Fichier .autosheet à écrire avec --bundle
    #[arg(long, value_name = "FILE")]
    bundle_out: Option<PathBuf>,
    /// Poids des observations vidéo dans le doigté (défaut 1 si --observations)
    #[arg(long)]
    observation_weight: Option<f64>,
    /// Liste les chapitres de la vidéo en JSON, sans rien transcrire
    #[arg(long)]
    chapters: bool,
    /// Transcrit seulement ce chapitre (numéroté à partir de 1)
    #[arg(long, value_name = "N")]
    chapter: Option<usize>,
    /// Écrit une vignette JPEG par chapitre dans ce dossier, avec --chapters
    #[arg(long, value_name = "DIR")]
    thumbnails: Option<PathBuf>,
    /// Autorise le téléchargement de la vidéo entière si la section échoue
    #[arg(long)]
    allow_full_download: bool,
    /// Génère depuis un fichier Guitar Pro 3/4/5, sans audio ni transcription
    #[arg(long, value_name = "FICHIER.gp3|gp4|gp5")]
    import_gp: Option<PathBuf>,
    /// Exporte une génération existante en fichier Guitar Pro 5
    #[arg(long, value_name = "DIR")]
    export_gp: Option<PathBuf>,
    /// Fichier .gp5 à écrire avec --export-gp
    #[arg(long, value_name = "FICHIER.gp5")]
    gp_out: Option<PathBuf>,
}

fn main() -> Result<()> {
    let cli = Cli::parse();
    validate_args(&cli)?;
    let fingering = !cli.no_fingering;
    let observations = match cli.observations.as_deref() {
        Some(path) => load_observations(path)?,
        None => Vec::new(),
    };
    let observation_weight = cli.observation_weight.unwrap_or(if observations.is_empty() { 0.0 } else { 1.0 });
    let tuning = match cli.tuning.as_deref() {
        Some(value) => Some(parse_tuning(value)?),
        None => None,
    };
    if cli.detect_harmonics {
        eprintln!("--detect-harmonics : détection non portée en Rust, option ignorée.");
    }
    if let Some(path) = cli.import_gp.as_deref() {
        return import_gp(path, &cli.out, cli.title.as_deref());
    }
    if let Some(directory) = cli.export_gp.as_deref() {
        let out = cli
            .gp_out
            .as_deref()
            .context("--export-gp requiert --gp-out <fichier.gp5>")?;
        return export_gp(directory, out);
    }
    if let Some(directory) = cli.bundle.as_deref() {
        let out = cli
            .bundle_out
            .as_deref()
            .context("--bundle requiert --bundle-out <fichier.autosheet>")?;
        return bundle_generation(directory, out);
    }
    if cli.chapters {
        let source = cli
            .source
            .as_deref()
            .context("source requise (URL ou fichier audio)")?;
        return list_chapters(source, cli.thumbnails.as_deref());
    }
    if let Some(directory) = cli.render_tab.as_deref() {
        return render_tab(directory);
    }
    if let Some(directory) = cli.rerender.as_deref() {
        return rerender(directory, tuning, fingering, &observations, observation_weight);
    }
    let source = cli
        .source
        .context("source requise (URL ou fichier audio)")?;
    generate(
        &source,
        &cli.out,
        tuning,
        cli.title.as_deref(),
        fingering,
        cli.chapter,
        cli.allow_full_download,
        &observations,
        observation_weight,
    )
}

/// Refuse les combinaisons d'options qui n'ont pas de sens.
fn validate_args(cli: &Cli) -> Result<()> {
    if cli.import_gp.is_some() {
        if cli.source.is_some() {
            bail!("--import-gp remplace la source, ne donnez pas d'URL ni de fichier audio");
        }
        if cli.chapters || cli.chapter.is_some() {
            bail!("--import-gp ne s'applique ni à --chapters ni à --chapter");
        }
        if cli.rerender.is_some() || cli.render_tab.is_some() {
            bail!("--import-gp ne s'applique ni à --rerender ni à --render-tab");
        }
        if cli.bundle.is_some() {
            bail!("--import-gp ne s'applique pas à --bundle");
        }
        if cli.tuning.is_some() {
            bail!("--import-gp reprend l'accordage du fichier, --tuning ne s'applique pas");
        }
    }
    if cli.chapters && cli.chapter.is_some() {
        bail!("--chapters et --chapter sont incompatibles");
    }
    if cli.export_gp.is_some() {
        if cli.gp_out.is_none() {
            bail!("--export-gp requiert --gp-out <fichier.gp5>");
        }
        if cli.source.is_some() {
            bail!("--export-gp lit une génération existante, ne donnez pas d'URL ni de fichier audio");
        }
        if cli.import_gp.is_some() {
            bail!("--export-gp ne s'applique pas à --import-gp");
        }
        if cli.rerender.is_some() || cli.render_tab.is_some() {
            bail!("--export-gp ne s'applique ni à --rerender ni à --render-tab");
        }
        if cli.chapters || cli.chapter.is_some() {
            bail!("--export-gp ne s'applique ni à --chapters ni à --chapter");
        }
        if cli.bundle.is_some() {
            bail!("--export-gp ne s'applique pas à --bundle");
        }
    } else if cli.gp_out.is_some() {
        bail!("--gp-out ne s'applique qu'à --export-gp");
    }
    if cli.chapters && (cli.rerender.is_some() || cli.render_tab.is_some()) {
        bail!("--chapters ne s'applique pas à --rerender ni à --render-tab");
    }
    if cli.thumbnails.is_some() && !cli.chapters {
        bail!("--thumbnails requiert --chapters");
    }
    if cli.chapter.is_some() {
        if cli.source.is_none() {
            bail!("--chapter requiert une source (URL YouTube)");
        }
        if cli.rerender.is_some() || cli.render_tab.is_some() {
            bail!("--chapter ne s'applique pas à --rerender ni à --render-tab");
        }
    }
    Ok(())
}

/// Imprime les chapitres de l'URL en tableau JSON sur stdout.
///
/// Avec un dossier de vignettes, chaque chapitre gagne son JPEG. Un flux vidéo
/// indisponible laisse les chapitres sans vignette, avec un avertissement.
fn list_chapters(source: &str, thumbnails_dir: Option<&Path>) -> Result<()> {
    if !is_url(source) {
        bail!("--chapters attend une URL YouTube, pas un fichier local");
    }
    let mut found = chapters::fetch_chapters(source)?;
    if let Some(directory) = thumbnails_dir {
        if let Err(error) = thumbnails::attach(&mut found, directory, source) {
            eprintln!("Vignettes indisponibles : {error:#}");
        }
    }
    println!("{}", chapters::to_json_array(&found)?);
    Ok(())
}

/// Parse un accordage « D2,A2,D3,A3,D4,F4 » (notes ou hauteurs MIDI).
fn parse_tuning(value: &str) -> Result<Tuning> {
    let parts: Vec<&str> = value.split(',').map(str::trim).filter(|p| !p.is_empty()).collect();
    if parts.len() != 6 {
        bail!("--tuning attend 6 hauteurs, de la corde grave à l'aiguë");
    }
    let mut tuning = STANDARD_TUNING;
    for (index, part) in parts.iter().enumerate() {
        tuning[index] = if let Ok(midi) = part.parse::<i32>() {
            midi
        } else {
            note_to_midi(part)?
        };
    }
    Ok(tuning)
}

fn note_to_midi(value: &str) -> Result<i32> {
    let mut chars = value.chars();
    let letter = chars
        .next()
        .context("note vide")?
        .to_ascii_uppercase();
    let mut semitone = match letter {
        'C' => 0,
        'D' => 2,
        'E' => 4,
        'F' => 5,
        'G' => 7,
        'A' => 9,
        'B' => 11,
        _ => bail!("note invalide : {value}"),
    };
    let rest: String = chars.collect();
    let mut rest = rest.as_str();
    while let Some(first) = rest.chars().next() {
        match first {
            '#' => {
                semitone += 1;
                rest = &rest[1..];
            }
            'b' => {
                semitone -= 1;
                rest = &rest[1..];
            }
            _ => break,
        }
    }
    let octave: i32 = rest
        .parse()
        .with_context(|| format!("octave invalide dans {value}"))?;
    Ok((octave + 1) * 12 + semitone)
}

fn generate(
    source: &str,
    out_dir: &Path,
    tuning: Option<Tuning>,
    title_override: Option<&str>,
    fingering: bool,
    chapter_index: Option<usize>,
    allow_full_download: bool,
    observations: &[HandObservation],
    observation_weight: f64,
) -> Result<()> {
    let is_url = is_url(source);
    if chapter_index.is_some() && !is_url {
        bail!("--chapter ne s'applique qu'à une URL YouTube");
    }
    let staging = staging_dir(out_dir)?;
    let result = (|| {
        let (audio, title, chapter) = if is_url {
            match chapter_index {
                Some(index) => {
                    let found = chapters::fetch_chapters(source)?;
                    let chapter = chapters::select(&found, index)?;
                    let audio = download_section(source, &staging, &chapter, allow_full_download)?;
                    let title = title_override
                        .map(str::to_string)
                        .unwrap_or_else(|| chapter.title.clone());
                    (audio, title, Some(chapter))
                }
                None => {
                    let audio = download_audio(source, &staging)?;
                    let title = fetch_title(source).unwrap_or_else(|| source.to_string());
                    (audio, title, None)
                }
            }
        } else {
            let source_path = Path::new(source);
            if !source_path.is_file() {
                bail!("fichier audio introuvable : {}", source_path.display());
            }
            let mut name = source_path
                .file_name()
                .context("nom de fichier invalide")?
                .to_os_string();
            if PRODUCT_NAMES.contains(&name.to_string_lossy().as_ref()) {
                name = format!("audio-{}", name.to_string_lossy()).into();
            }
            let audio = staging.join(name);
            fs::copy(source_path, &audio)
                .with_context(|| format!("copie de {}", source_path.display()))?;
            let title = title_override
                .map(str::to_string)
                .unwrap_or_else(|| {
                    source_path
                        .file_stem()
                        .map(|stem| stem.to_string_lossy().to_string())
                        .unwrap_or_else(|| source.to_string())
                });
            (audio, title, None)
        };

        println!("Transcription de {} ...", audio.display());
        let samples = auto_sheet_audio::decode_mono(&audio, SAMPLE_RATE)?;
        let midi_notes = auto_sheet_transcribe::transcribe(&samples, SAMPLE_RATE)?;
        let (grid, beats_per_bar) = rhythm(&samples, &midi_notes);
        let tuning = tuning.unwrap_or(STANDARD_TUNING);
        let notes = place_notes(
            &midi_notes,
            &tuning,
            &grid,
            fingering,
            observations,
            observation_weight,
        );
        let bpm = grid.tempo_bpm(None);

        let audio_name = audio
            .file_name()
            .map(|name| name.to_string_lossy().to_string());
        let paths = render_outputs(
            &staging,
            audio_name.as_deref(),
            &notes,
            &midi_notes,
            &grid,
            &tuning,
            &title,
            bpm,
            beats_per_bar,
        )?;
        let manifest = Manifest {
            source: source.to_string(),
            title,
            created_at: now_rfc3339(),
            files: paths,
            cell_ms: round1(60000.0 / (bpm * 4.0)),
            note_count: notes.len(),
            bpm: Some(round1(bpm)),
            tuning: Some(tuning.to_vec()),
            beats: grid.beats.clone(),
            beats_per_bar: Some(beats_per_bar),
            harmonic_count: Some(notes.iter().filter(|note| note.harmonic).count()),
        };
        let chapter_json = chapter.as_ref().map(Chapter::to_json);
        write_manifest(&staging, &manifest, chapter_json.as_ref())?;
        Ok((staging.clone(), manifest))
    })();

    match result {
        Ok((staging, manifest)) => {
            publish(out_dir, &staging)?;
            println!("Terminé. Fichiers produits dans {} :", out_dir.display());
            for name in manifest_names(&manifest) {
                println!("  - {}", out_dir.join(name).display());
            }
            Ok(())
        }
        Err(error) => {
            let _ = fs::remove_dir_all(&staging);
            Err(error)
        }
    }
}

/// Génère une sortie complète depuis un fichier Guitar Pro, sans audio.
///
/// Aucune transcription n'a lieu : `transcription.mid` est écrit à partir des
/// notes importées, avec les mêmes hauteurs et les mêmes temps que
/// `lecture.mid`. Le fichier reste donc présent pour le manifeste et pour l'app
/// macOS, qui attendent un `files.midi` valide.
fn import_gp(source: &Path, out_dir: &Path, title_override: Option<&str>) -> Result<()> {
    let imported = gp::read_file(source)?;
    let title = match title_override {
        Some(value) => value.to_string(),
        None if !imported.title.is_empty() => imported.title.clone(),
        None => source
            .file_stem()
            .map(|stem| stem.to_string_lossy().to_string())
            .unwrap_or_else(|| source.display().to_string()),
    };
    let bpm = imported.bpm;
    let beats_per_bar = imported.beats_per_bar;
    let midi_notes: Vec<MidiNote> = imported
        .notes
        .iter()
        .map(|note| MidiNote {
            start: note.start,
            end: note.end,
            pitch: note.pitch,
        })
        .collect();
    let staging = staging_dir(out_dir)?;
    let result = (|| -> Result<Manifest> {
        let files = render_outputs(
            &staging,
            None,
            &imported.notes,
            &midi_notes,
            &imported.grid,
            &imported.tuning,
            &title,
            bpm,
            beats_per_bar,
        )?;
        let manifest = Manifest {
            source: source.to_string_lossy().to_string(),
            title: title.clone(),
            created_at: now_rfc3339(),
            files,
            cell_ms: round1(60000.0 / (bpm * 4.0)),
            note_count: imported.notes.len(),
            bpm: Some(round1(bpm)),
            tuning: Some(imported.tuning.to_vec()),
            beats: imported.grid.beats.clone(),
            beats_per_bar: Some(beats_per_bar),
            harmonic_count: Some(imported.notes.iter().filter(|note| note.harmonic).count()),
        };
        write_manifest(&staging, &manifest, None)?;
        Ok(manifest)
    })();
    match result {
        Ok(manifest) => {
            publish(out_dir, &staging)?;
            println!(
                "Import Guitar Pro terminé. Fichiers produits dans {} :",
                out_dir.display()
            );
            for name in manifest_names(&manifest) {
                println!("  - {}", out_dir.join(name).display());
            }
            Ok(())
        }
        Err(error) => {
            let _ = fs::remove_dir_all(&staging);
            Err(error)
        }
    }
}

/// Écrit la génération `directory` en `.gp5` et imprime le chemin produit.
fn export_gp(directory: &Path, out: &Path) -> Result<()> {
    let written = gp_export::export(directory, out)?;
    println!("{}", written.path.display());
    Ok(())
}

fn rhythm(samples: &[f32], midi_notes: &[MidiNote]) -> (Grid, u8) {
    if let Some(analysis) = analyse_rhythm(samples, SAMPLE_RATE) {
        return (Grid::from_beats(analysis.beats), analysis.meter);
    }
    // Repli identique au moteur Python : grille uniforme déduite des attaques MIDI.
    let onsets: Vec<f64> = midi_notes.iter().map(|note| note.start).collect();
    (
        Grid::uniform(auto_sheet_tab::estimate_cell_duration(&onsets)),
        4,
    )
}

fn is_url(source: &str) -> bool {
    source.starts_with("http://") || source.starts_with("https://")
}

fn download_audio(url: &str, directory: &Path) -> Result<PathBuf> {
    let template = directory.join("audio.%(ext)s");
    let status = Command::new("yt-dlp")
        .args([
            "-f",
            "bestaudio/best",
            "-x",
            "--audio-format",
            "wav",
            "--audio-quality",
            "0",
            "-o",
            &template.to_string_lossy(),
            url,
        ])
        .status()
        .context("yt-dlp introuvable (brew install yt-dlp)")?;
    if !status.success() {
        bail!("yt-dlp a échoué ({status})");
    }
    let audio = directory.join("audio.wav");
    if !audio.is_file() {
        bail!("yt-dlp n'a pas produit {}", audio.display());
    }
    Ok(audio)
}

/// Récupère l'audio du chapitre sans télécharger la vidéo entière.
///
/// 1. section lue à distance par ffmpeg sur l'URL du flux audio,
/// 2. sinon `yt-dlp --download-sections`,
/// 3. sinon téléchargement complet, uniquement avec `--allow-full-download`.
fn download_section(
    url: &str,
    directory: &Path,
    chapter: &Chapter,
    allow_full_download: bool,
) -> Result<PathBuf> {
    let span = chapter.end - chapter.start;
    if span <= 0.0 {
        bail!(
            "chapitre {} sans durée ({} s → {} s)",
            chapter.index,
            chapter.start,
            chapter.end
        );
    }
    let audio = directory.join("audio.wav");
    match extract_stream_section(url, &audio, chapter) {
        Ok(()) => return Ok(audio),
        Err(error) => eprintln!("Section directe indisponible : {error:#}"),
    }
    match download_sections(url, &audio, chapter) {
        Ok(()) => return Ok(audio),
        Err(error) => eprintln!("Section via yt-dlp indisponible : {error:#}"),
    }
    if !allow_full_download {
        bail!(
            "chapitre {} ({:.1} s → {:.1} s) : section impossible à extraire sans télécharger \
             toute la vidéo ; relancer avec --allow-full-download pour l'autoriser",
            chapter.index,
            chapter.start,
            chapter.end
        );
    }
    eprintln!("Repli demandé : téléchargement de la vidéo entière puis découpe ffmpeg.");
    let full_dir = directory.join("full");
    fs::create_dir_all(&full_dir)?;
    let full = download_audio(url, &full_dir)?;
    cut_audio(&full, &audio, chapter.start, chapter.end)?;
    if !duration_matches(&audio, span) {
        bail!(
            "découpe de {} inattendue : {} s au lieu de {} s",
            audio.display(),
            probe_duration(&audio).unwrap_or(f64::NAN),
            round1(span)
        );
    }
    Ok(audio)
}

/// Extrait la section en lisant le flux audio à distance avec ffmpeg.
fn extract_stream_section(url: &str, output: &Path, chapter: &Chapter) -> Result<()> {
    let span = chapter.end - chapter.start;
    let mut last_error: Option<String> = None;
    for stream in &audio_stream_urls(url)? {
        match ffmpeg_section(stream, output, chapter.start, span) {
            Ok(()) if duration_matches(output, span) => return Ok(()),
            Ok(()) => {
                last_error = Some(format!(
                    "durée de {} s au lieu de {} s",
                    probe_duration(output).unwrap_or(f64::NAN),
                    round1(span)
                ));
            }
            Err(error) => last_error = Some(format!("{error:#}")),
        }
        fs::remove_file(output).ok();
    }
    bail!(
        "{}",
        last_error.unwrap_or_else(|| "aucun flux audio".to_string())
    )
}

/// URL des flux audio de la vidéo, HLS d'abord.
///
/// ffmpeg saute directement au segment utile dans une playlist HLS, alors
/// qu'un flux DASH se lit depuis le début, et YouTube bride alors le débit :
/// 202 s d'audio mettent 4 min au lieu de 10 s.
fn audio_stream_urls(url: &str) -> Result<Vec<String>> {
    let output = Command::new("yt-dlp")
        .args(["-f", "bestaudio[protocol*=m3u8]/bestaudio", "-g", url])
        .output()
        .context("yt-dlp introuvable (brew install yt-dlp)")?;
    if !output.status.success() {
        bail!("yt-dlp n'a pas résolu le flux audio ({})", output.status);
    }
    let text = String::from_utf8_lossy(&output.stdout);
    let urls: Vec<String> = text
        .lines()
        .map(str::trim)
        .filter(|line| line.starts_with("http"))
        .map(str::to_string)
        .collect();
    if urls.is_empty() {
        bail!("yt-dlp n'a renvoyé aucune URL de flux audio");
    }
    Ok(urls)
}

/// Découpe [start, start + span] d'un flux distant avec ffmpeg.
fn ffmpeg_section(stream: &str, output: &Path, start: f64, span: f64) -> Result<()> {
    let mut child = Command::new("ffmpeg")
        .args(["-hide_banner", "-loglevel", "error", "-nostdin", "-y"])
        .args(["-ss", &format_seconds(start), "-t", &format_seconds(span)])
        .arg("-i")
        .arg(stream)
        .args(["-vn", "-ac", "1", "-ar", "22050"])
        .arg(output)
        .spawn()
        .context("ffmpeg introuvable (brew install ffmpeg)")?;
    match wait_with_timeout(&mut child, SECTION_TIMEOUT)? {
        Some(true) if output.is_file() => Ok(()),
        Some(_) => bail!("ffmpeg n'a pas produit {}", output.display()),
        None => bail!(
            "ffmpeg interrompu après {} s de lecture du flux",
            SECTION_TIMEOUT.as_secs()
        ),
    }
}

/// Attend un processus enfant, en le tuant au-delà du délai imparti.
fn wait_with_timeout(child: &mut Child, timeout: Duration) -> Result<Option<bool>> {
    let started = Instant::now();
    loop {
        if let Some(status) = child.try_wait()? {
            return Ok(Some(status.success()));
        }
        if started.elapsed() >= timeout {
            child.kill().ok();
            child.wait().ok();
            return Ok(None);
        }
        thread::sleep(Duration::from_millis(100));
    }
}

/// Extrait la section avec `yt-dlp --download-sections`.
fn download_sections(url: &str, audio: &Path, chapter: &Chapter) -> Result<()> {
    let span = chapter.end - chapter.start;
    let template = audio.with_file_name("audio.%(ext)s");
    let section = format!(
        "*{}-{}",
        format_seconds(chapter.start),
        format_seconds(chapter.end)
    );
    let status = Command::new("yt-dlp")
        .args([
            "-f",
            "bestaudio/best",
            "-x",
            "--audio-format",
            "wav",
            "--audio-quality",
            "0",
            "--download-sections",
            &section,
            "-o",
            &template.to_string_lossy(),
            url,
        ])
        .status()
        .context("yt-dlp introuvable (brew install yt-dlp)")?;
    if !status.success() {
        bail!("yt-dlp a échoué ({status})");
    }
    if !audio.is_file() {
        bail!("yt-dlp n'a produit aucune piste");
    }
    if !duration_matches(audio, span) {
        let found = probe_duration(audio).unwrap_or(f64::NAN);
        fs::remove_file(audio).ok();
        bail!(
            "section de {} s au lieu de {} s : la coupe ne tombe pas sur le début du chapitre",
            found,
            round1(span)
        );
    }
    Ok(())
}

/// Durée d'un fichier audio lue par ffprobe.
fn probe_duration(path: &Path) -> Option<f64> {
    let output = Command::new("ffprobe")
        .args([
            "-v",
            "error",
            "-show_entries",
            "format=duration",
            "-of",
            "default=nw=1:nk=1",
        ])
        .arg(path)
        .output()
        .ok()?;
    if !output.status.success() {
        return None;
    }
    String::from_utf8_lossy(&output.stdout).trim().parse().ok()
}

/// Tolérance sur la durée d'une section, en secondes.
const SECTION_TOLERANCE: f64 = 0.5;

/// Garde-fou sur la lecture d'un flux distant par ffmpeg.
const SECTION_TIMEOUT: Duration = Duration::from_secs(120);

fn duration_matches(path: &Path, expected: f64) -> bool {
    match probe_duration(path) {
        Some(duration) => (duration - expected).abs() <= SECTION_TOLERANCE,
        None => false,
    }
}

/// Extrait [start, end] d'un fichier audio avec ffmpeg.
fn cut_audio(input: &Path, output: &Path, start: f64, end: f64) -> Result<()> {
    let status = Command::new("ffmpeg")
        .args(["-hide_banner", "-loglevel", "error", "-y"])
        .arg("-ss")
        .arg(format_seconds(start))
        .arg("-to")
        .arg(format_seconds(end))
        .arg("-i")
        .arg(input)
        .arg(output)
        .status()
        .context("ffmpeg introuvable (brew install ffmpeg)")?;
    if !status.success() || !output.is_file() {
        bail!("ffmpeg n'a pas produit {}", output.display());
    }
    Ok(())
}

fn format_seconds(value: f64) -> String {
    format!("{:.3}", value.max(0.0))
}

fn fetch_title(url: &str) -> Option<String> {
    let output = Command::new("yt-dlp")
        .args(["--skip-download", "--print", "%(title)s", url])
        .output()
        .ok()?;
    if !output.status.success() {
        return None;
    }
    let text = String::from_utf8_lossy(&output.stdout);
    text.lines().last().map(str::to_string)
}

fn render_outputs(
    directory: &Path,
    audio_name: Option<&str>,
    notes: &[TabNote],
    midi_notes: &[MidiNote],
    grid: &Grid,
    tuning: &Tuning,
    title: &str,
    bpm: f64,
    beats_per_bar: u8,
) -> Result<ManifestFiles> {
    let midi = directory.join("transcription.mid");
    write_midi(midi_notes, bpm, &midi)?;
    let playback = directory.join("lecture.mid");
    auto_sheet_render::write_playback_midi(notes, grid, tuning, &playback)?;
    let musicxml = directory.join("partition.musicxml");
    auto_sheet_musicxml::write_musicxml(notes, grid, tuning, title, bpm, beats_per_bar, &musicxml)?;
    let svg = directory.join("partition.svg");
    let svg_written = render_svg(&musicxml, &svg);
    let tab_musicxml = directory.join("tablature.musicxml");
    auto_sheet_musicxml::write_tab_musicxml(
        notes,
        grid,
        tuning,
        title,
        bpm,
        beats_per_bar,
        &tab_musicxml,
    )?;
    let tab_svg_path = directory.join("tablature.svg");
    let tab_svg_written = render_svg(&tab_musicxml, &tab_svg_path);
    let tab = directory.join("tablature.tab");
    fs::write(
        &tab,
        auto_sheet_tab::render_ascii(notes, tuning, Some(beats_per_bar), bpm),
    )?;
    let tab_pdf = directory.join("tablature.pdf");
    auto_sheet_render::tab_to_pdf(notes, grid, tuning, beats_per_bar, title, &tab_pdf)?;
    let tab_json = directory.join("tablature.json");
    write_tab_document(&tab_json, notes, grid, tuning, beats_per_bar)?;

    Ok(ManifestFiles {
        audio: audio_name.map(str::to_string),
        midi: "transcription.mid".into(),
        playback: Some("lecture.mid".into()),
        musicxml: "partition.musicxml".into(),
        tab: "tablature.tab".into(),
        svg: svg_written.then(|| "partition.svg".into()),
        tab_pdf: Some("tablature.pdf".into()),
        tab_json: Some("tablature.json".into()),
        tab_musicxml: Some("tablature.musicxml".into()),
        tab_svg: tab_svg_written.then(|| "tablature.svg".into()),
    })
}

fn write_midi(notes: &[MidiNote], bpm: f64, path: &Path) -> Result<()> {
    use midly::{Format, Header, MetaMessage, MidiMessage, Smf, Timing, TrackEvent, TrackEventKind};
    let ticks_per_beat = 480u16;
    let beat_seconds = 60.0 / bpm.max(1.0);
    let mut events: Vec<(u64, u8, u8, u8)> = Vec::new();
    for note in notes {
        let start = (note.start / beat_seconds * ticks_per_beat as f64).max(0.0) as u64;
        let end = (note.end / beat_seconds * ticks_per_beat as f64).max(0.0) as u64;
        let pitch = note.pitch.clamp(0, 127) as u8;
        events.push((start, 0x90, pitch, 100));
        events.push((end, 0x80, pitch, 0));
    }
    events.sort_by(|a, b| a.0.cmp(&b.0).then(a.1.cmp(&b.1)));
    let mut track: Vec<TrackEvent> = Vec::new();
    let tempo_us = (60_000_000.0 / bpm.max(1.0)) as u32;
    track.push(TrackEvent {
        delta: 0.into(),
        kind: TrackEventKind::Meta(MetaMessage::Tempo(tempo_us.into())),
    });
    let mut previous = 0u64;
    for (tick, status, key, velocity) in events {
        let delta = (tick - previous) as u32;
        previous = tick;
        let message = match status {
            0x90 => MidiMessage::NoteOn {
                key: key.into(),
                vel: velocity.into(),
            },
            _ => MidiMessage::NoteOff {
                key: key.into(),
                vel: velocity.into(),
            },
        };
        track.push(TrackEvent {
            delta: delta.into(),
            kind: TrackEventKind::Midi {
                channel: 0.into(),
                message,
            },
        });
    }
    let smf = Smf {
        header: Header::new(Format::SingleTrack, Timing::Metrical(ticks_per_beat.into())),
        tracks: vec![track],
    };
    let mut buffer = Vec::new();
    smf.write(&mut buffer)
        .map_err(|error| anyhow::anyhow!("écriture MIDI : {error}"))?;
    fs::write(path, buffer)?;
    Ok(())
}

fn write_tab_document(
    path: &Path,
    notes: &[TabNote],
    grid: &Grid,
    tuning: &Tuning,
    beats_per_bar: u8,
) -> Result<()> {
    let mut kept: BTreeMap<(i64, usize), &TabNote> = BTreeMap::new();
    for note in notes {
        let key = (note.cell, note.string);
        match kept.get(&key) {
            Some(existing) if existing.fret >= note.fret => {}
            _ => {
                kept.insert(key, note);
            }
        }
    }
    let document = TabDocument {
        tuning: tuning.to_vec(),
        beats_per_bar: Some(beats_per_bar),
        cell_ms: Some(round1(60000.0 / (grid.tempo_bpm(None) * 4.0))),
        beats: grid.beats.clone(),
        notes: kept
            .values()
            .map(|note| TabDocumentNote {
                cell: note.cell,
                string: note.string,
                fret: note.fret,
                harmonic: note.harmonic,
            })
            .collect(),
    };
    fs::write(path, serde_json::to_vec_pretty(&document)?)?;
    Ok(())
}

fn render_svg(musicxml: &Path, out: &Path) -> bool {
    let available = Command::new("verovio")
        .arg("--version")
        .output()
        .map(|output| output.status.success())
        .unwrap_or(false);
    if !available {
        eprintln!("verovio introuvable : partition.svg ignoré.");
        return false;
    }
    match Command::new("verovio")
        .arg("-o")
        .arg(out)
        .arg(musicxml)
        .status()
    {
        Ok(status) if status.success() => true,
        _ => {
            eprintln!("verovio a échoué : partition.svg ignoré.");
            false
        }
    }
}

fn place_notes(
    midi_notes: &[MidiNote],
    tuning: &Tuning,
    grid: &Grid,
    fingering: bool,
    observations: &[HandObservation],
    observation_weight: f64,
) -> Vec<TabNote> {
    let notes = extract_notes(midi_notes, tuning, grid);
    if !fingering {
        return notes;
    }
    let mut options = auto_sheet_fingering::FingeringOptions::default();
    options.observation_weight = observation_weight;
    if observations.is_empty() {
        auto_sheet_fingering::optimize(&notes, tuning, &options)
    } else {
        auto_sheet_fingering::optimize_with_observations(
            &notes,
            tuning,
            &options,
            grid,
            observations,
        )
    }
}

fn rerender(
    directory: &Path,
    tuning: Option<Tuning>,
    fingering: bool,
    observations: &[HandObservation],
    observation_weight: f64,
) -> Result<()> {
    let manifest_path = directory.join("manifest.json");
    let data = fs::read(&manifest_path).context("manifeste introuvable")?;
    let manifest: Manifest = serde_json::from_slice(&data)?;
    let chapter = manifest_chapter(&data);
    let midi = directory.join(&manifest.files.midi);
    let midi_notes = read_midi(&midi)?;
    let tuning = tuning
        .or_else(|| manifest.tuning.as_ref().and_then(|values| to_tuning(values)))
        .unwrap_or(STANDARD_TUNING);
    let (grid, beats_per_bar) = match manifest
        .files
        .audio
        .as_ref()
        .map(|name| directory.join(name))
        .filter(|path| path.is_file())
    {
        Some(audio) => match auto_sheet_audio::decode_mono(&audio, SAMPLE_RATE) {
            Ok(samples) => rhythm(&samples, &midi_notes),
            Err(_) => (
                Grid::uniform(auto_sheet_tab::estimate_cell_duration(
                    &midi_notes.iter().map(|note| note.start).collect::<Vec<_>>(),
                )),
                manifest.beats_per_bar.unwrap_or(4),
            ),
        },
        None => (
            Grid::uniform(auto_sheet_tab::estimate_cell_duration(
                &midi_notes.iter().map(|note| note.start).collect::<Vec<_>>(),
            )),
            manifest.beats_per_bar.unwrap_or(4),
        ),
    };
    let notes = place_notes(
        &midi_notes,
        &tuning,
        &grid,
        fingering,
        observations,
        observation_weight,
    );
    let bpm = grid.tempo_bpm(None);
    let staging = staging_dir(directory)?;
    let files = render_outputs(
        &staging,
        None,
        &notes,
        &midi_notes,
        &grid,
        &tuning,
        &manifest.title,
        bpm,
        beats_per_bar,
    )?;
    let updated = Manifest {
        source: manifest.source,
        title: manifest.title,
        created_at: manifest.created_at,
        files: ManifestFiles {
            audio: manifest.files.audio.clone(),
            ..files
        },
        cell_ms: round1(60000.0 / (bpm * 4.0)),
        note_count: notes.len(),
        bpm: Some(round1(bpm)),
        tuning: Some(tuning.to_vec()),
        beats: grid.beats.clone(),
        beats_per_bar: Some(beats_per_bar),
        harmonic_count: Some(notes.iter().filter(|note| note.harmonic).count()),
    };
    write_manifest(&staging, &updated, chapter.as_ref())?;
    publish(directory, &staging)?;
    println!("Accordage appliqué dans {}.", directory.display());
    Ok(())
}

fn render_tab(directory: &Path) -> Result<()> {
    let manifest_data = fs::read(directory.join("manifest.json"))?;
    let manifest: Manifest = serde_json::from_slice(&manifest_data)?;
    let chapter = manifest_chapter(&manifest_data);
    let document: TabDocument =
        serde_json::from_slice(&fs::read(directory.join("tablature.json"))?)?;
    let (notes, grid, tuning) = document.into_notes()?;
    let beats_per_bar = manifest.beats_per_bar.unwrap_or(4);
    let bpm = grid.tempo_bpm(None);
    let staging = staging_dir(directory)?;
    let tab = staging.join("tablature.tab");
    fs::write(
        &tab,
        auto_sheet_tab::render_ascii(&notes, &tuning, Some(beats_per_bar), bpm),
    )?;
    auto_sheet_render::tab_to_pdf(
        &notes,
        &grid,
        &tuning,
        beats_per_bar,
        &manifest.title,
        &staging.join("tablature.pdf"),
    )?;
    auto_sheet_render::write_playback_midi(&notes, &grid, &tuning, &staging.join("lecture.mid"))?;
    auto_sheet_musicxml::write_tab_musicxml(
        &notes,
        &grid,
        &tuning,
        &manifest.title,
        bpm,
        beats_per_bar,
        &staging.join("tablature.musicxml"),
    )?;
    let tab_svg_written = render_svg(&staging.join("tablature.musicxml"), &staging.join("tablature.svg"));
    write_tab_document(
        &staging.join("tablature.json"),
        &notes,
        &grid,
        &tuning,
        beats_per_bar,
    )?;
    let mut files = manifest.files.clone();
    files.tab = "tablature.tab".into();
    files.tab_pdf = Some("tablature.pdf".into());
    files.playback = Some("lecture.mid".into());
    files.tab_json = Some("tablature.json".into());
    files.tab_musicxml = Some("tablature.musicxml".into());
    files.tab_svg = tab_svg_written.then(|| "tablature.svg".into());
    let updated = Manifest {
        files,
        cell_ms: round1(60000.0 / (bpm * 4.0)),
        note_count: notes.len(),
        bpm: Some(round1(bpm)),
        beats: grid.beats.clone(),
        beats_per_bar: Some(beats_per_bar),
        harmonic_count: Some(notes.iter().filter(|note| note.harmonic).count()),
        ..manifest
    };
    write_manifest(&staging, &updated, chapter.as_ref())?;
    publish(directory, &staging)?;
    println!("Tablature régénérée depuis tablature.json.");
    Ok(())
}

fn to_tuning(values: &[i32]) -> Option<Tuning> {
    if values.len() != 6 {
        return None;
    }
    let mut tuning = STANDARD_TUNING;
    tuning.copy_from_slice(&values[..6]);
    Some(tuning)
}

fn write_manifest(directory: &Path, manifest: &Manifest, chapter: Option<&Value>) -> Result<()> {
    let mut value = serde_json::to_value(manifest)?;
    if let (Some(field), Some(object)) = (chapter, value.as_object_mut()) {
        object.insert("chapter".to_string(), field.clone());
    }
    fs::write(
        directory.join("manifest.json"),
        serde_json::to_vec_pretty(&value)?,
    )?;
    Ok(())
}

/// Relit le champ `chapter` d'un manifeste existant, pour le préserver.
fn manifest_chapter(data: &[u8]) -> Option<Value> {
    let value: Value = serde_json::from_slice(data).ok()?;
    value.get("chapter").cloned()
}

fn manifest_names(manifest: &Manifest) -> Vec<String> {
    let mut names = vec![manifest.files.midi.clone(), manifest.files.musicxml.clone(), manifest.files.tab.clone()];
    names.extend(manifest.files.audio.clone());
    names.extend(manifest.files.playback.clone());
    names.extend(manifest.files.svg.clone());
    names.extend(manifest.files.tab_pdf.clone());
    names.extend(manifest.files.tab_json.clone());
    names.push("manifest.json".into());
    names
}

fn staging_dir(parent: &Path) -> Result<PathBuf> {
    fs::create_dir_all(parent).with_context(|| format!("création de {}", parent.display()))?;
    let directory = parent.join(format!(".auto_sheet-{}", std::process::id()));
    if directory.exists() {
        fs::remove_dir_all(&directory)?;
    }
    fs::create_dir(&directory)?;
    Ok(directory)
}

fn publish(out_dir: &Path, staging: &Path) -> Result<()> {
    for entry in fs::read_dir(staging)? {
        let entry = entry?;
        if !entry.file_type()?.is_file() {
            continue;
        }
        let destination = out_dir.join(entry.file_name());
        if destination.exists() {
            fs::remove_file(&destination).ok();
        }
        fs::rename(entry.path(), &destination)
            .or_else(|_| fs::copy(entry.path(), &destination).map(|_| ()))
            .with_context(|| format!("publication de {}", destination.display()))?;
    }
    fs::remove_dir_all(staging).ok();
    Ok(())
}

fn round1(value: f64) -> f64 {
    (value * 10.0).round() / 10.0
}

fn now_rfc3339() -> String {
    use time::format_description::well_known::Rfc3339;
    use time::OffsetDateTime;
    OffsetDateTime::now_utc()
        .format(&Rfc3339)
        .unwrap_or_else(|_| "1970-01-01T00:00:00Z".to_string())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_note_names() {
        assert_eq!(note_to_midi("D2").unwrap(), 38);
        assert_eq!(note_to_midi("A2").unwrap(), 45);
        assert_eq!(note_to_midi("A#3").unwrap(), 58);
        assert_eq!(note_to_midi("F4").unwrap(), 65);
        assert!(note_to_midi("H2").is_err());
    }

    #[test]
    fn parses_tunings() {
        assert_eq!(parse_tuning("D2,A2,D3,A3,D4,F4").unwrap(), [38, 45, 50, 57, 62, 65]);
        assert_eq!(parse_tuning("38,45,50,57,62,65").unwrap(), [38, 45, 50, 57, 62, 65]);
        assert!(parse_tuning("D2,A2,D3").is_err());
    }

    fn cli(args: &[&str]) -> Cli {
        Cli::try_parse_from(args).expect("arguments refusés par clap")
    }

    #[test]
    fn chapters_flag_takes_the_url_before_or_after() {
        let before = cli(&["auto-sheet", "--chapters", "https://youtu.be/x"]);
        assert!(before.chapters);
        assert_eq!(before.source.as_deref(), Some("https://youtu.be/x"));
        let after = cli(&["auto-sheet", "https://youtu.be/x", "--chapters"]);
        assert!(after.chapters);
        assert_eq!(after.source.as_deref(), Some("https://youtu.be/x"));
        assert!(validate_args(&before).is_ok());
        assert!(validate_args(&after).is_ok());
    }

    #[test]
    fn chapter_is_parsed_and_validated() {
        let parsed = cli(&["auto-sheet", "https://youtu.be/x", "--chapter", "2"]);
        assert_eq!(parsed.chapter, Some(2));
        assert!(validate_args(&parsed).is_ok());
    }

    #[test]
    fn chapter_without_source_is_rejected() {
        let parsed = cli(&["auto-sheet", "--chapter", "2"]);
        let error = validate_args(&parsed).unwrap_err().to_string();
        assert!(error.contains("--chapter requiert une source"), "{error}");
    }

    #[test]
    fn chapter_and_chapters_are_incompatible() {
        let parsed = cli(&[
            "auto-sheet",
            "https://youtu.be/x",
            "--chapters",
            "--chapter",
            "1",
        ]);
        let error = validate_args(&parsed).unwrap_err().to_string();
        assert!(error.contains("incompatibles"), "{error}");
    }

    #[test]
    fn thumbnails_flag_requires_chapters() {
        let parsed = cli(&[
            "auto-sheet",
            "--chapters",
            "https://youtu.be/x",
            "--thumbnails",
            "vignettes",
        ]);
        assert_eq!(parsed.thumbnails.as_deref(), Some(Path::new("vignettes")));
        assert!(validate_args(&parsed).is_ok());

        let alone = cli(&[
            "auto-sheet",
            "https://youtu.be/x",
            "--thumbnails",
            "vignettes",
        ]);
        let error = validate_args(&alone).unwrap_err().to_string();
        assert!(error.contains("--thumbnails requiert --chapters"), "{error}");
    }

    #[test]
    fn chapter_rejects_a_local_file() {
        let error = generate(
            "morceau.wav",
            Path::new("output"),
            None,
            None,
            true,
            Some(1),
            false,
            &[],
            0.0,
        )
        .unwrap_err()
        .to_string();
        assert!(error.contains("URL YouTube"), "{error}");
    }

    #[test]
    fn duration_check_rejects_a_non_audio_file() {
        assert!(!duration_matches(Path::new("Cargo.toml"), 5.0));
    }

    fn gp5_fixture() -> PathBuf {
        Path::new(env!("CARGO_MANIFEST_DIR")).join("../../fixtures/gp5_six_notes.gp5")
    }

    #[test]
    fn import_gp_writes_every_file_and_the_manifest() {
        let directory = tempfile::tempdir().unwrap();
        let out = directory.path().join("sortie");
        let fixture = gp5_fixture();
        import_gp(&fixture, &out, Some("Titre importé")).unwrap();

        for name in [
            "tablature.json",
            "lecture.mid",
            "partition.musicxml",
            "tablature.musicxml",
            "tablature.tab",
            "tablature.pdf",
            "transcription.mid",
            "manifest.json",
        ] {
            assert!(out.join(name).is_file(), "{name} manquant");
        }

        let manifest: Value =
            serde_json::from_slice(&std::fs::read(out.join("manifest.json")).unwrap()).unwrap();
        assert_eq!(manifest["title"], "Titre importé");
        assert_eq!(manifest["source"], fixture.to_string_lossy().as_ref());
        assert_eq!(manifest["noteCount"], 6);
        assert_eq!(manifest["bpm"], 100.0);
        assert_eq!(manifest["beatsPerBar"], 4);
        assert_eq!(manifest["cellMs"], 150.0);
        assert_eq!(
            manifest["tuning"],
            serde_json::json!([40, 45, 50, 55, 59, 64])
        );
        assert_eq!(manifest["harmonicCount"], 0);
        assert!(manifest["files"]["audio"].is_null());
        assert_eq!(manifest["files"]["midi"], "transcription.mid");
        assert_eq!(manifest["files"]["playback"], "lecture.mid");

        let document: TabDocument =
            serde_json::from_slice(&std::fs::read(out.join("tablature.json")).unwrap()).unwrap();
        assert_eq!(document.cell_ms, Some(150.0));
        assert_eq!(document.beats_per_bar, Some(4));
        let cells: Vec<(i64, usize, i32)> = document
            .notes
            .iter()
            .map(|note| (note.cell, note.string, note.fret))
            .collect();
        assert_eq!(
            cells,
            vec![
                (0, 0, 3),
                (4, 1, 5),
                (8, 2, 5),
                (12, 3, 4),
                (16, 4, 3),
                (20, 5, 3)
            ]
        );

        // Le MIDI de transcription porte les mêmes hauteurs que la tablature.
        let midi_notes = auto_sheet_model::read_midi(&out.join("transcription.mid")).unwrap();
        let pitches: Vec<i32> = midi_notes.iter().map(|note| note.pitch).collect();
        assert_eq!(pitches, vec![43, 50, 55, 59, 62, 67]);
    }

    #[test]
    fn import_gp_keeps_the_file_title_without_override() {
        let directory = tempfile::tempdir().unwrap();
        let out = directory.path().join("sortie");
        import_gp(&gp5_fixture(), &out, None).unwrap();
        let manifest: Value =
            serde_json::from_slice(&std::fs::read(out.join("manifest.json")).unwrap()).unwrap();
        assert_eq!(manifest["title"], "Fixture GP5 six notes");
    }

    #[test]
    fn import_gp_rejects_a_gpx_file_before_writing_anything() {
        let directory = tempfile::tempdir().unwrap();
        let out = directory.path().join("sortie");
        let gpx = directory.path().join("morceau.gpx");
        std::fs::write(&gpx, b"archive Guitar Pro 6").unwrap();
        let error = import_gp(&gpx, &out, None).unwrap_err().to_string();
        assert!(error.contains("alphaTab"), "{error}");
        assert!(!out.exists());
    }

    #[test]
    fn import_gp_takes_the_flag_and_refuses_a_source() {
        let parsed = cli(&[
            "auto-sheet",
            "--import-gp",
            "morceau.gp5",
            "--out",
            "sortie",
        ]);
        assert_eq!(parsed.import_gp.as_deref(), Some(Path::new("morceau.gp5")));
        assert!(validate_args(&parsed).is_ok());

        let with_source = cli(&["auto-sheet", "morceau.wav", "--import-gp", "morceau.gp5"]);
        let error = validate_args(&with_source).unwrap_err().to_string();
        assert!(error.contains("remplace la source"), "{error}");

        let with_tuning = cli(&[
            "auto-sheet",
            "--import-gp",
            "morceau.gp5",
            "--tuning",
            "D2,A2,D3,A3,D4,F4",
        ]);
        let error = validate_args(&with_tuning).unwrap_err().to_string();
        assert!(error.contains("--tuning"), "{error}");
    }
}


#[derive(serde::Deserialize)]
struct ObservationsFile {
    #[serde(default)]
    windows: Vec<ObservationWindow>,
}

#[derive(serde::Deserialize)]
struct ObservationWindow {
    start_s: f64,
    end_s: f64,
    fret_median: f64,
    #[serde(default)]
    fret_mad: Option<f64>,
    #[serde(default)]
    confidence_mean: Option<f64>,
}

fn load_observations(path: &Path) -> Result<Vec<HandObservation>> {
    let data = fs::read(path).with_context(|| format!("lecture de {}", path.display()))?;
    let file: ObservationsFile = serde_json::from_slice(&data)
        .with_context(|| format!("JSON d'observations invalide : {}", path.display()))?;
    Ok(file
        .windows
        .into_iter()
        .filter(|window| window.end_s > window.start_s)
        .map(|window| HandObservation {
            start: window.start_s,
            end: window.end_s,
            fret: window.fret_median,
            confidence: window.confidence_mean.unwrap_or(0.5).clamp(0.0, 1.0),
            dispersion: window.fret_mad.unwrap_or(0.5),
        })
        .collect())
}


/// Crée une archive `.autosheet` (zip) d'une génération, à envoyer par AirDrop.
fn bundle_generation(directory: &Path, out: &Path) -> Result<()> {
    use std::io::Write;
    use zip::write::SimpleFileOptions;
    use zip::CompressionMethod;
    use zip::ZipWriter;

    let manifest = directory.join("manifest.json");
    if !manifest.is_file() {
        bail!("manifeste introuvable dans {}", directory.display());
    }
    if out.exists() {
        fs::remove_file(out).ok();
    }
    if let Some(parent) = out.parent() {
        fs::create_dir_all(parent)?;
    }
    let file = fs::File::create(out).with_context(|| format!("création de {}", out.display()))?;
    let mut zip = ZipWriter::new(file);
    let options = SimpleFileOptions::default().compression_method(CompressionMethod::Deflated);
    let mut entries: Vec<PathBuf> = fs::read_dir(directory)?
        .filter_map(Result::ok)
        .filter(|entry| entry.file_type().map(|kind| kind.is_file()).unwrap_or(false))
        .map(|entry| entry.path())
        .collect();
    entries.sort();
    for entry in entries {
        let Some(name) = entry.file_name().map(|name| name.to_string_lossy().to_string()) else {
            continue;
        };
        if name.starts_with('.') {
            continue;
        }
        zip.start_file(name, options)?;
        let data = fs::read(&entry)?;
        zip.write_all(&data)?;
    }
    zip.finish()?;
    println!("Archive écrite : {}", out.display());
    Ok(())
}


#[cfg(test)]
mod bundle_tests {
    use super::bundle_generation;

    #[test]
    fn bundles_a_generation_as_zip() {
        let directory = tempfile::tempdir().unwrap();
        std::fs::write(directory.path().join("manifest.json"), b"{}").unwrap();
        std::fs::write(directory.path().join("audio.wav"), b"data").unwrap();
        std::fs::write(directory.path().join(".hidden"), b"x").unwrap();
        let out = directory.path().join("export.autosheet");
        bundle_generation(directory.path(), &out).unwrap();

        let file = std::fs::File::open(&out).unwrap();
        let mut archive = zip::ZipArchive::new(file).unwrap();
        let names: Vec<String> = (0..archive.len())
            .map(|index| archive.by_index(index).unwrap().name().to_string())
            .collect();
        assert!(names.contains(&"manifest.json".to_string()));
        assert!(names.contains(&"audio.wav".to_string()));
        assert!(!names.iter().any(|name| name.starts_with('.')));
    }
}

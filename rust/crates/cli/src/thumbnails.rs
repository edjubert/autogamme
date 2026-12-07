//! Vignettes de chapitre : un JPEG par chapitre, extrait du flux vidéo HLS.
//!
//! ffmpeg saute directement au segment utile d'une playlist HLS, donc une
//! vignette coûte quelques secondes au lieu du téléchargement de la vidéo.

use std::fs;
use std::path::Path;
use std::process::Command;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::Mutex;
use std::thread;

use anyhow::{bail, Context, Result};

use crate::chapters::Chapter;
use crate::format_seconds;

/// Part de la durée du chapitre après laquelle la frame est prise.
const OFFSET_RATIO: f64 = 0.1;
/// Plafond du décalage, pour éviter les frames de transition.
const MAX_OFFSET: f64 = 20.0;
/// Plafond de vignettes extraites en parallèle.
const MAX_THREADS: usize = 4;

/// Nom du JPEG d'un chapitre, indexé à partir de 1.
pub fn file_name(index: usize) -> String {
    format!("{index}.jpg")
}

/// Instant de capture d'un chapitre : 10 % de sa durée, plafonné à 20 s.
pub fn capture_time(chapter: &Chapter) -> f64 {
    let span = (chapter.end - chapter.start).max(0.0);
    chapter.start.max(0.0) + (span * OFFSET_RATIO).min(MAX_OFFSET)
}

/// Extrait une vignette par chapitre dans `directory` et renseigne son chemin.
///
/// Une vignette déjà écrite et non vide est réutilisée. Un échec ponctuel
/// laisse le chapitre sans vignette. L'erreur renvoyée ne concerne que
/// l'indisponibilité du flux vidéo.
pub fn attach(chapters: &mut [Chapter], directory: &Path, video_url: &str) -> Result<()> {
    if chapters.is_empty() {
        return Ok(());
    }
    fs::create_dir_all(directory)
        .with_context(|| format!("création de {}", directory.display()))?;
    let directory = fs::canonicalize(directory).unwrap_or_else(|_| directory.to_path_buf());
    for chapter in chapters.iter_mut() {
        chapter.thumbnail = existing_thumbnail(chapter, &directory);
    }
    let pending: Vec<usize> = chapters
        .iter()
        .enumerate()
        .filter(|(_, chapter)| chapter.thumbnail.is_none())
        .map(|(position, _)| position)
        .collect();
    if pending.is_empty() {
        return Ok(());
    }
    let stream = video_stream_url(video_url)?;
    for (position, thumbnail) in render_all(chapters, &pending, &stream, &directory) {
        chapters[position].thumbnail = thumbnail;
    }
    Ok(())
}

/// Chemin absolu de la vignette déjà présente, sinon `None`.
fn existing_thumbnail(chapter: &Chapter, directory: &Path) -> Option<String> {
    let target = directory.join(file_name(chapter.index));
    let size = fs::metadata(&target).ok()?.len();
    (size > 0).then(|| target.to_string_lossy().to_string())
}

/// URL du flux vidéo HLS, première ligne renvoyée par yt-dlp.
pub fn video_stream_url(url: &str) -> Result<String> {
    let output = Command::new("yt-dlp")
        .args(["-f", "bestvideo[height<=360][protocol*=m3u8]", "-g", url])
        .output()
        .context("yt-dlp introuvable (brew install yt-dlp)")?;
    if !output.status.success() {
        bail!("yt-dlp n'a pas résolu le flux vidéo ({})", output.status);
    }
    let text = String::from_utf8_lossy(&output.stdout);
    let stream = text
        .lines()
        .map(str::trim)
        .find(|line| line.starts_with("http"))
        .context("yt-dlp n'a renvoyé aucune URL de flux vidéo")?;
    Ok(stream.to_string())
}

/// Extrait les vignettes manquantes, au plus `MAX_THREADS` en parallèle.
fn render_all(
    chapters: &[Chapter],
    pending: &[usize],
    stream: &str,
    directory: &Path,
) -> Vec<(usize, Option<String>)> {
    let cursor = AtomicUsize::new(0);
    let rendered = Mutex::new(Vec::with_capacity(pending.len()));
    let threads = pending.len().min(MAX_THREADS);
    thread::scope(|scope| {
        for _ in 0..threads {
            scope.spawn(|| loop {
                let slot = cursor.fetch_add(1, Ordering::Relaxed);
                let Some(&position) = pending.get(slot) else {
                    break;
                };
                let chapter = &chapters[position];
                let target = directory.join(file_name(chapter.index));
                let outcome = match render(stream, chapter, &target) {
                    Ok(()) => Some(target.to_string_lossy().to_string()),
                    Err(error) => {
                        eprintln!(
                            "vignette du chapitre {} indisponible : {error:#}",
                            chapter.index
                        );
                        None
                    }
                };
                let mut rendered = rendered
                    .lock()
                    .unwrap_or_else(|poisoned| poisoned.into_inner());
                rendered.push((position, outcome));
            });
        }
    });
    rendered
        .into_inner()
        .unwrap_or_else(|poisoned| poisoned.into_inner())
}

/// Extrait une frame du flux HLS à l'instant de capture du chapitre.
fn render(stream: &str, chapter: &Chapter, target: &Path) -> Result<()> {
    let status = Command::new("ffmpeg")
        .args(["-y", "-loglevel", "error", "-nostdin", "-f", "hls"])
        .args(["-ss", &format_seconds(capture_time(chapter))])
        .arg("-i")
        .arg(stream)
        .args(["-frames:v", "1", "-vf", "scale=320:-2"])
        .arg(target)
        .status()
        .context("ffmpeg introuvable (brew install ffmpeg)")?;
    if !status.success() {
        bail!("ffmpeg a échoué ({status})");
    }
    if fs::metadata(target).map(|meta| meta.len()).unwrap_or(0) == 0 {
        bail!("ffmpeg n'a pas produit {}", target.display());
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::chapters::Chapter;

    fn chapter(index: usize, start: f64, end: f64) -> Chapter {
        Chapter {
            index,
            title: format!("Chapitre {index}"),
            start,
            end,
            thumbnail: None,
        }
    }

    fn assert_close(value: f64, expected: f64) {
        assert!(
            (value - expected).abs() < 1e-6,
            "{value} au lieu de {expected}"
        );
    }

    #[test]
    fn capture_time_takes_ten_percent_of_the_chapter() {
        assert_close(capture_time(&chapter(1, 0.0, 300.0)), 20.0);
        assert_close(capture_time(&chapter(2, 260.5, 400.0)), 274.45);
        assert_close(capture_time(&chapter(3, 10.0, 12.0)), 10.2);
    }

    #[test]
    fn capture_time_is_capped_at_twenty_seconds() {
        assert_close(capture_time(&chapter(1, 400.0, 400.0 + 3600.0)), 420.0);
        assert_close(capture_time(&chapter(2, 0.0, 1800.0)), 20.0);
    }

    #[test]
    fn capture_time_stays_inside_a_chapter() {
        for chapter in [
            chapter(1, 0.0, 0.0),
            chapter(2, 5.0, 5.0),
            chapter(3, 0.0, 19.0),
        ] {
            let time = capture_time(&chapter);
            assert!(
                time >= chapter.start
                    && time <= chapter.start + (chapter.end - chapter.start).max(0.0),
                "{time} hors de {chapter:?}"
            );
        }
    }

    #[test]
    fn thumbnail_names_follow_the_chapter_index() {
        assert_eq!(file_name(1), "1.jpg");
        assert_eq!(file_name(12), "12.jpg");
        let directory = Path::new("/tmp/vignettes");
        assert_eq!(
            directory.join(file_name(3)),
            Path::new("/tmp/vignettes/3.jpg")
        );
    }

    #[test]
    fn existing_thumbnails_are_reused_and_empty_files_ignored() {
        let root = tempfile::tempdir().expect("dossier temporaire");
        let directory = root.path().join("vignettes");
        fs::create_dir_all(&directory).expect("création du dossier");
        fs::write(directory.join("1.jpg"), b"jpeg").expect("écriture du JPEG");
        fs::write(directory.join("2.jpg"), b"").expect("écriture du fichier vide");

        let chapters = [chapter(1, 0.0, 30.0), chapter(2, 30.0, 60.0)];
        let first = existing_thumbnail(&chapters[0], &directory).expect("vignette existante");
        assert!(first.ends_with("/vignettes/1.jpg"), "{first}");
        assert!(Path::new(&first).is_absolute(), "{first}");
        assert!(existing_thumbnail(&chapters[1], &directory).is_none());
    }

    #[test]
    fn attach_reuses_existing_thumbnails_without_network() {
        let root = tempfile::tempdir().expect("dossier temporaire");
        let directory = root.path().join("vignettes");
        fs::create_dir_all(&directory).expect("création du dossier");
        fs::write(directory.join("1.jpg"), b"jpeg").expect("écriture du JPEG");
        let mut chapters = [chapter(1, 0.0, 30.0)];

        attach(&mut chapters, &directory, "https://exemple.invalid/video")
            .expect("aucune vignette à extraire");

        let thumbnail = chapters[0].thumbnail.as_deref().expect("vignette reprise");
        assert!(thumbnail.ends_with("/vignettes/1.jpg"), "{thumbnail}");
    }

    #[test]
    #[ignore = "réseau : résout le flux vidéo et extrait la vignette avec yt-dlp/ffmpeg"]
    fn renders_a_thumbnail_from_a_real_video() {
        let root = tempfile::tempdir().expect("dossier temporaire");
        let directory = root.path().join("vignettes");
        let mut chapters = [chapter(1, 0.0, 19.0)];

        attach(
            &mut chapters,
            &directory,
            "https://www.youtube.com/watch?v=jNQXAC9IVRw",
        )
        .expect("le flux vidéo doit être disponible");

        let thumbnail = chapters[0]
            .thumbnail
            .as_deref()
            .expect("la vignette doit être extraite");
        let bytes = fs::metadata(thumbnail).expect("JPEG présent").len();
        assert!(bytes > 1024, "{bytes} octets pour {thumbnail}");
        let header = fs::read(thumbnail).expect("lecture du JPEG");
        assert_eq!(&header[..2], b"\xff\xd8", "en-tête JPEG attendu");
    }
}

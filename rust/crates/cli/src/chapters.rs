//! Chapitres YouTube : lecture des métadonnées yt-dlp et sélection d'un chapitre.

use anyhow::{bail, Context, Result};
use serde::{Deserialize, Serialize};
use serde_json::Value;
use std::process::Command;

/// Métadonnées renvoyées par `yt-dlp --skip-download --dump-json`.
#[derive(Debug, Clone, Deserialize)]
pub struct Metadata {
    #[serde(default)]
    pub title: Option<String>,
    #[serde(default)]
    pub duration: Option<f64>,
    #[serde(default)]
    pub chapters: Option<Vec<RawChapter>>,
}

#[derive(Debug, Clone, Deserialize)]
pub struct RawChapter {
    #[serde(default)]
    pub title: Option<String>,
    #[serde(default)]
    pub start_time: Option<f64>,
    #[serde(default)]
    pub end_time: Option<f64>,
}

/// Chapitre normalisé, index 1-based, bornes en secondes.
#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct Chapter {
    pub index: usize,
    pub title: String,
    pub start: f64,
    pub end: f64,
    /// Chemin absolu du JPEG du chapitre, seulement avec `--thumbnails`.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub thumbnail: Option<String>,
}

impl Metadata {
    /// Chapitres normalisés, dans l'ordre de la vidéo. Vide si la vidéo n'en a pas.
    pub fn chapters(&self) -> Vec<Chapter> {
        let raw = self.chapters.clone().unwrap_or_default();
        let mut chapters = Vec::with_capacity(raw.len());
        let mut previous_end = 0.0;
        for (position, item) in raw.iter().enumerate() {
            let start = round3(item.start_time.unwrap_or(previous_end).max(0.0));
            let mut end = item
                .end_time
                .or_else(|| raw.get(position + 1).and_then(|next| next.start_time))
                .or(self.duration)
                .unwrap_or(start);
            if end < start {
                end = start;
            }
            let end = round3(end);
            chapters.push(Chapter {
                index: position + 1,
                title: self.chapter_title(item, position),
                start,
                end,
                thumbnail: None,
            });
            previous_end = end;
        }
        chapters
    }

    fn chapter_title(&self, item: &RawChapter, position: usize) -> String {
        match item.title.as_deref().map(str::trim) {
            Some(title) if !title.is_empty() => title.to_string(),
            _ => self
                .title
                .as_deref()
                .map(str::trim)
                .filter(|title| !title.is_empty())
                .map(str::to_string)
                .unwrap_or_else(|| format!("Chapitre {}", position + 1)),
        }
    }
}

/// Sélectionne un chapitre par numéro, en refusant les valeurs hors bornes.
pub fn select(chapters: &[Chapter], index: usize) -> Result<Chapter> {
    if chapters.is_empty() {
        bail!("cette vidéo n'a aucun chapitre");
    }
    if index == 0 {
        bail!("--chapter attend un numéro à partir de 1");
    }
    match chapters.get(index - 1) {
        Some(chapter) => Ok(chapter.clone()),
        None => bail!(
            "--chapter {index} hors bornes : la vidéo a {} chapitre(s)",
            chapters.len()
        ),
    }
}

impl Chapter {
    /// Forme JSON publiée sur stdout par `--chapters` et dans le manifeste.
    pub fn to_json(&self) -> Value {
        serde_json::to_value(self).unwrap_or(Value::Null)
    }
}

/// Tableau JSON compact des chapitres, tel qu'imprimé par `--chapters`.
pub fn to_json_array(chapters: &[Chapter]) -> Result<String> {
    Ok(serde_json::to_string(chapters)?)
}

/// Lit les métadonnées de la vidéo avec `yt-dlp --skip-download --dump-json`.
pub fn fetch_metadata(url: &str) -> Result<Metadata> {
    let output = Command::new("yt-dlp")
        .args(["--skip-download", "--dump-json", url])
        .output()
        .context("yt-dlp introuvable (brew install yt-dlp)")?;
    if !output.status.success() {
        bail!("yt-dlp a échoué ({})", output.status);
    }
    let text = String::from_utf8_lossy(&output.stdout);
    // Une URL de playlist produit une ligne JSON par entrée : on garde la première.
    let line = text
        .lines()
        .find(|line| !line.trim().is_empty())
        .context("yt-dlp n'a renvoyé aucune métadonnée")?;
    let metadata: Metadata = serde_json::from_str(line).context("métadonnées yt-dlp illisibles")?;
    Ok(metadata)
}

/// Récupère les chapitres d'une URL.
pub fn fetch_chapters(url: &str) -> Result<Vec<Chapter>> {
    Ok(fetch_metadata(url)?.chapters())
}

fn round3(value: f64) -> f64 {
    (value * 1000.0).round() / 1000.0
}

#[cfg(test)]
mod tests {
    use super::*;

    const FIXTURE: &str = include_str!(concat!(
        env!("CARGO_MANIFEST_DIR"),
        "/../../fixtures/yt_metadata_chapters.json"
    ));

    fn metadata(source: &str) -> Metadata {
        serde_json::from_str(source).expect("métadonnées illisibles")
    }

    #[test]
    fn parses_three_chapters_from_fixture() {
        let chapters = metadata(FIXTURE).chapters();
        assert_eq!(chapters.len(), 3);
        assert_eq!(chapters[0].index, 1);
        assert_eq!(chapters[0].title, "Introduction");
        assert_eq!(chapters[0].start, 0.0);
        assert_eq!(chapters[0].end, 260.5);
        assert_eq!(chapters[1].index, 2);
        assert_eq!(chapters[1].title, "Thème principal");
        assert_eq!(chapters[1].start, 260.5);
        assert_eq!(chapters[1].end, 400.0);
        assert_eq!(chapters[2].index, 3);
        assert_eq!(chapters[2].title, "Variations");
        assert_eq!(chapters[2].start, 400.0);
    }

    #[test]
    fn last_chapter_without_end_falls_back_on_video_duration() {
        let chapters = metadata(FIXTURE).chapters();
        assert_eq!(chapters[2].end, 502.5);
    }

    #[test]
    fn chapter_bounds_are_contiguous_and_positive() {
        let chapters = metadata(FIXTURE).chapters();
        for pair in chapters.windows(2) {
            assert_eq!(pair[0].end, pair[1].start);
        }
        for chapter in &chapters {
            assert!(chapter.end > chapter.start, "chapitre vide : {chapter:?}");
        }
    }

    #[test]
    fn missing_end_without_duration_stops_at_next_start() {
        let source = r#"{"title":"Vidéo","chapters":[
            {"start_time":10,"title":"A"},
            {"start_time":20,"title":"B"}
        ]}"#;
        let chapters = metadata(source).chapters();
        assert_eq!(chapters[0].start, 10.0);
        assert_eq!(chapters[0].end, 20.0);
        assert_eq!(chapters[1].start, 20.0);
        assert_eq!(chapters[1].end, 20.0);
    }

    #[test]
    fn chapter_without_title_falls_back_on_video_title() {
        let source = r#"{"title":"Vidéo","chapters":[{"start_time":0,"end_time":5}]}"#;
        let chapters = metadata(source).chapters();
        assert_eq!(chapters[0].title, "Vidéo");

        let untitled = metadata(r#"{"chapters":[{"start_time":0,"end_time":5}]}"#);
        assert_eq!(untitled.chapters()[0].title, "Chapitre 1");
    }

    #[test]
    fn no_chapters_gives_an_empty_list() {
        let chapters = metadata(r#"{"title":"Vidéo","duration":30}"#).chapters();
        assert!(chapters.is_empty());
        assert_eq!(to_json_array(&chapters).unwrap(), "[]");
    }

    #[test]
    fn selection_rejects_out_of_bounds_indices() {
        let chapters = metadata(FIXTURE).chapters();
        assert_eq!(select(&chapters, 1).unwrap().index, 1);
        assert_eq!(select(&chapters, 3).unwrap().title, "Variations");
        let high = select(&chapters, 4).unwrap_err().to_string();
        assert!(high.contains("hors bornes"), "{high}");
        assert!(select(&chapters, 0).is_err());
    }

    #[test]
    fn selection_rejects_a_video_without_chapters() {
        let error = select(&[], 1).unwrap_err().to_string();
        assert!(error.contains("aucun chapitre"), "{error}");
    }

    #[test]
    fn json_array_keeps_the_contract_shape() {
        let chapters = metadata(FIXTURE).chapters();
        let json = to_json_array(&chapters).unwrap();
        assert_eq!(
            json,
            concat!(
                "[{\"index\":1,\"title\":\"Introduction\",\"start\":0.0,\"end\":260.5},",
                "{\"index\":2,\"title\":\"Thème principal\",\"start\":260.5,\"end\":400.0},",
                "{\"index\":3,\"title\":\"Variations\",\"start\":400.0,\"end\":502.5}]"
            )
        );
    }

    #[test]
    fn json_without_thumbnails_keeps_the_previous_shape() {
        let chapters = metadata(FIXTURE).chapters();
        let json = to_json_array(&chapters).unwrap();
        assert!(!json.contains("thumbnail"), "{json}");
        assert!(json.contains(r#""end":260.5},"#), "{json}");
    }

    #[test]
    fn json_adds_thumbnail_only_on_the_chapters_that_have_one() {
        let mut chapters = metadata(FIXTURE).chapters();
        chapters[1].thumbnail = Some("/tmp/vignettes/2.jpg".to_string());
        let json: Value = serde_json::from_str(&to_json_array(&chapters).unwrap()).unwrap();
        assert_eq!(
            json[1],
            serde_json::json!({
                "index": 2,
                "title": "Thème principal",
                "start": 260.5,
                "end": 400.0,
                "thumbnail": "/tmp/vignettes/2.jpg",
            })
        );
        assert!(json[0].get("thumbnail").is_none(), "{json}");
        assert!(json[2].get("thumbnail").is_none(), "{json}");
        assert_eq!(
            chapters[1].to_json()["thumbnail"],
            Value::String("/tmp/vignettes/2.jpg".to_string())
        );
        assert!(chapters[0].to_json().get("thumbnail").is_none());
    }

    #[test]
    #[ignore = "réseau : interroge yt-dlp sur YouTube"]
    fn fetches_chapters_from_a_real_video() {
        let chapters = fetch_chapters("https://www.youtube.com/watch?v=jNQXAC9IVRw")
            .expect("yt-dlp doit répondre");
        for chapter in &chapters {
            assert!(
                chapter.end >= chapter.start,
                "bornes incohérentes : {chapter:?}"
            );
            assert!(chapter.index >= 1);
        }
    }
}

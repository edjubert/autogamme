//! Import d'un fichier Guitar Pro 3, 4 ou 5.
//!
//! Le fichier remplace l'audio : on reprend la première piste non percussive,
//! son accordage, le tempo et la métrique du morceau, puis on place chaque note
//! sur une grille de doubles croches. Rien n'est transcrit, aucune hauteur n'est
//! estimée, les frettes sont celles du fichier.

use std::collections::BTreeMap;
use std::path::Path;

use anyhow::{bail, Context, Result};
use auto_sheet_model::{Grid, TabNote, Tuning, CELLS_PER_BEAT, STANDARD_TUNING};
use guitarpro::model::legacy::key_signature::{Duration, DURATION_QUARTER_TIME};
use guitarpro::{NoteType, Song, TimeSignature, Track};

/// Cordes prises en charge par le moteur, de la plus grave à la plus aiguë.
const STRING_COUNT: i64 = 6;

/// Tempo de repli quand le fichier n'en déclare aucun.
pub(crate) const DEFAULT_BPM: f64 = 120.0;

/// Métrique de repli quand le fichier n'a aucun en-tête de mesure.
pub(crate) const DEFAULT_BEATS_PER_BAR: u8 = 4;

/// Ce qu'un fichier Guitar Pro apporte à une génération.
#[derive(Debug, Clone)]
pub struct GpImport {
    /// Titre déclaré dans le fichier, vide s'il n'y en a pas.
    pub title: String,
    pub tuning: Tuning,
    pub bpm: f64,
    /// Métrique de la première mesure, en temps par mesure.
    pub beats_per_bar: u8,
    /// Grille uniforme, une case par double croche du tempo importé.
    pub grid: Grid,
    /// Une note par corde et par case, triées par case puis par corde.
    pub notes: Vec<TabNote>,
}

/// Lit un `.gp3`, un `.gp4` ou un `.gp5`.
pub fn read_file(path: &Path) -> Result<GpImport> {
    let data = std::fs::read(path).with_context(|| format!("lecture de {}", path.display()))?;
    let song = read_song(path, &data)?;
    import_song(&song)
}

/// Choisit le lecteur du crate selon l'extension et refuse le reste.
///
/// GPX (Guitar Pro 6) et GP (Guitar Pro 7 et suivants) ne sont pas lus ici : la
/// page alphaTab du spike les ouvre déjà, pas ce module.
fn read_song(path: &Path, data: &[u8]) -> Result<Song> {
    let extension = path
        .extension()
        .map(|value| value.to_string_lossy().to_ascii_lowercase())
        .unwrap_or_default();
    let mut song = Song::default();
    match extension.as_str() {
        "gp3" => song
            .read_gp3(data)
            .with_context(|| format!("lecture Guitar Pro 3 de {}", path.display()))?,
        "gp4" => song
            .read_gp4(data)
            .with_context(|| format!("lecture Guitar Pro 4 de {}", path.display()))?,
        "gp5" => song
            .read_gp5(data)
            .with_context(|| format!("lecture Guitar Pro 5 de {}", path.display()))?,
        "gpx" | "gp" => bail!(
            "{} : GPX et GP7 ne sont pas importés, seul le visualiseur alphaTab les ouvre pour l'instant",
            path.display()
        ),
        other => bail!(
            "{} : extension « {} » inconnue, --import-gp attend un .gp3, un .gp4 ou un .gp5",
            path.display(),
            if other.is_empty() { "sans" } else { other }
        ),
    }
    Ok(song)
}

/// Extrait notes, accordage, tempo et métrique d'une chanson déjà lue.
fn import_song(song: &Song) -> Result<GpImport> {
    let track = first_melodic_track(song)
        .context("aucune piste non percussive dans le fichier Guitar Pro")?;
    let tuning = tuning_from_strings(&track.strings)?;
    let bpm = if song.tempo > 0 {
        f64::from(song.tempo)
    } else {
        DEFAULT_BPM
    };
    let beats_per_bar = song
        .measure_headers
        .first()
        .map(|header| header.time_signature.numerator)
        .filter(|numerator| *numerator > 0)
        .map(|numerator| numerator as u8)
        .unwrap_or(DEFAULT_BEATS_PER_BAR)
        .clamp(1, 16);
    let grid = Grid::uniform(60.0 / (bpm * CELLS_PER_BEAT as f64));
    let notes = collect_notes(song, track, &tuning, &grid);
    if notes.is_empty() {
        bail!("la piste « {} » ne contient aucune note", track.name);
    }
    Ok(GpImport {
        title: song.name.trim().to_string(),
        tuning,
        bpm,
        beats_per_bar,
        grid,
        notes,
    })
}

/// Première piste qui n'est pas de la batterie.
fn first_melodic_track(song: &Song) -> Option<&Track> {
    song.tracks.iter().find(|track| !track.percussion_track)
}

/// `Track::strings` numérote les cordes de 1 (aiguë) à 6 (grave), l'accordage
/// du moteur va de la grave à l'aiguë.
pub(crate) fn tuning_from_strings(strings: &[(i8, i8)]) -> Result<Tuning> {
    if strings.len() as i64 != STRING_COUNT {
        bail!(
            "piste à {} cordes : seules les pistes à {STRING_COUNT} cordes sont importées",
            strings.len()
        );
    }
    let mut tuning = STANDARD_TUNING;
    let mut seen = [false; STRING_COUNT as usize];
    for (number, pitch) in strings {
        let index = STRING_COUNT - i64::from(*number);
        if !(0..STRING_COUNT).contains(&index) {
            bail!("corde {number} hors des {STRING_COUNT} cordes attendues");
        }
        let index = index as usize;
        if seen[index] {
            bail!("corde {number} déclarée deux fois");
        }
        tuning[index] = i32::from(*pitch);
        seen[index] = true;
    }
    Ok(tuning)
}

/// Place les notes de la piste sur la grille, une note par corde et par case.
fn collect_notes(song: &Song, track: &Track, tuning: &Tuning, grid: &Grid) -> Vec<TabNote> {
    let ticks_per_cell = DURATION_QUARTER_TIME / CELLS_PER_BEAT;
    let mut measure_start = 0i64;
    let mut kept: BTreeMap<(i64, usize), TabNote> = BTreeMap::new();
    for measure in &track.measures {
        let signature = song
            .measure_headers
            .get(measure.header_index)
            .map(|header| &header.time_signature)
            .unwrap_or(&measure.time_signature);
        // Chaque mesure démarre après les cases de la précédente, y compris
        // quand la métrique change en cours de morceau.
        let mut ticks = 0i64;
        if let Some(voice) = measure.voices.first() {
            for beat in &voice.beats {
                let cell = measure_start + (ticks + ticks_per_cell / 2) / ticks_per_cell;
                for note in &beat.notes {
                    let Some(entry) = tab_note(note, cell, tuning, grid) else {
                        continue;
                    };
                    match kept.get(&(cell, entry.string)) {
                        // Un accord peut doubler une corde après un bend, on
                        // garde la frette la plus basse, comme `tablature.json`.
                        Some(existing) if existing.fret <= entry.fret => {}
                        _ => {
                            kept.insert((cell, entry.string), entry);
                        }
                    }
                }
                ticks += beat_ticks(&beat.duration);
            }
        }
        measure_start += measure_cells(signature);
    }
    kept.into_values().collect()
}

/// Une note du fichier, ramenée aux conventions du moteur, ou `None` si elle ne
/// se place pas (silence, corde hors accordage).
fn tab_note(note: &guitarpro::Note, cell: i64, tuning: &Tuning, grid: &Grid) -> Option<TabNote> {
    if note.kind == NoteType::Rest || note.string < 1 {
        return None;
    }
    let string = STRING_COUNT - i64::from(note.string);
    if !(0..STRING_COUNT).contains(&string) {
        return None;
    }
    let string = string as usize;
    let fret = i32::from(note.value);
    if fret < 0 {
        return None;
    }
    let (start, end) = grid.cell_span(cell);
    Some(TabNote {
        start,
        end,
        pitch: tuning[string] + fret,
        string,
        fret,
        cell,
        harmonic: note.effect.harmonic.is_some(),
    })
}

/// Durée d'un temps en ticks du format Guitar Pro.
///
/// Un triolet écrit en croche dure deux tiers d'une croche, donc
/// `times / enters` et non l'inverse.
pub(crate) fn beat_ticks(duration: &Duration) -> i64 {
    let value = i64::from(duration.value.max(1));
    let mut ticks = DURATION_QUARTER_TIME * 4 / value;
    if duration.dotted {
        ticks += ticks / 2;
    }
    if duration.double_dotted {
        ticks += ticks / 4;
    }
    if duration.tuplet_times > 1 {
        ticks = ticks * i64::from(duration.tuplet_times) / i64::from(duration.tuplet_enters.max(1));
    }
    ticks.max(1)
}

/// Nombre de doubles croches d'une mesure.
fn measure_cells(signature: &TimeSignature) -> i64 {
    let numerator = i64::from(signature.numerator).max(1);
    let denominator = i64::from(signature.denominator.value).max(1);
    (numerator * CELLS_PER_BEAT * 4 / denominator).max(1)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn fixture(name: &str) -> std::path::PathBuf {
        Path::new(env!("CARGO_MANIFEST_DIR"))
            .join("../../fixtures")
            .join(name)
    }

    #[test]
    fn reads_the_six_notes_fixture() {
        let imported = read_file(&fixture("gp5_six_notes.gp5")).expect("fixture lisible");
        assert_eq!(imported.title, "Fixture GP5 six notes");
        assert_eq!(imported.bpm, 100.0);
        assert_eq!(imported.beats_per_bar, 4);
        assert_eq!(imported.tuning, [40, 45, 50, 55, 59, 64]);
        let found: Vec<(i64, usize, i32)> = imported
            .notes
            .iter()
            .map(|note| (note.cell, note.string, note.fret))
            .collect();
        assert_eq!(
            found,
            vec![
                (0, 0, 3),
                (4, 1, 5),
                (8, 2, 5),
                (12, 3, 4),
                (16, 4, 3),
                (20, 5, 3),
            ]
        );
        // Sol2 (corde 6 à vide Mi2 + 3) pour la première note.
        assert_eq!(imported.notes[0].pitch, 43);
        assert_eq!(imported.notes[5].pitch, 67);
        assert!(imported.notes.iter().all(|note| !note.harmonic));
        assert!(imported.grid.is_uniform());
    }

    #[test]
    fn refuses_a_gpx_file() {
        let directory = tempfile::tempdir().unwrap();
        let path = directory.path().join("morceau.gpx");
        std::fs::write(&path, b"peu importe le contenu").unwrap();
        let error = read_file(&path).unwrap_err().to_string();
        assert!(error.contains("alphaTab"), "{error}");
    }

    #[test]
    fn refuses_a_file_that_is_not_guitar_pro() {
        let directory = tempfile::tempdir().unwrap();
        let path = directory.path().join("morceau.gp5");
        std::fs::write(&path, b"ceci n'est pas un fichier Guitar Pro").unwrap();
        let error = read_file(&path).unwrap_err().to_string();
        assert!(error.contains("Guitar Pro 5"), "{error}");
    }

    #[test]
    fn refuses_an_unknown_extension() {
        let directory = tempfile::tempdir().unwrap();
        let path = directory.path().join("morceau.mid");
        std::fs::write(&path, b"x").unwrap();
        let error = read_file(&path).unwrap_err().to_string();
        assert!(error.contains("extension"), "{error}");
    }

    #[test]
    fn skips_the_percussion_track() {
        let mut song = Song::default();
        let mut drums = Track::default();
        drums.percussion_track = true;
        drums.name = "Batterie".to_string();
        song.tracks.push(drums);
        let mut guitar = Track::default();
        guitar.name = "Guitare".to_string();
        song.tracks.push(guitar);
        assert_eq!(
            first_melodic_track(&song).map(|track| track.name.as_str()),
            Some("Guitare")
        );
    }

    #[test]
    fn inverts_string_numbers_into_a_tuning() {
        let strings = [(1, 64), (2, 59), (3, 55), (4, 50), (5, 45), (6, 40)];
        assert_eq!(
            tuning_from_strings(&strings).unwrap(),
            [40, 45, 50, 55, 59, 64]
        );
        let drop_d = [(1, 64), (2, 59), (3, 55), (4, 50), (5, 45), (6, 38)];
        assert_eq!(
            tuning_from_strings(&drop_d).unwrap(),
            [38, 45, 50, 55, 59, 64]
        );
        assert!(tuning_from_strings(&strings[..4]).is_err());
    }

    #[test]
    fn tuplets_shorten_the_beat() {
        let eighth = Duration {
            value: 8,
            ..Duration::default()
        };
        let triplet = Duration {
            value: 8,
            tuplet_enters: 3,
            tuplet_times: 2,
            ..Duration::default()
        };
        assert_eq!(beat_ticks(&eighth), 480);
        assert_eq!(beat_ticks(&triplet), 320);
        let dotted = Duration {
            value: 4,
            dotted: true,
            ..Duration::default()
        };
        assert_eq!(beat_ticks(&dotted), 1440);
    }

    #[test]
    fn measures_hold_sixteen_cells_in_four_four() {
        assert_eq!(measure_cells(&TimeSignature::default()), 16);
        let three_four = TimeSignature {
            numerator: 3,
            ..TimeSignature::default()
        };
        assert_eq!(measure_cells(&three_four), 12);
    }
}

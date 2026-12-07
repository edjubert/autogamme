//! Tests d'or du crate audio, sur les fixtures générées par le moteur Python.

use std::path::PathBuf;

use auto_sheet_audio::{beat_times, decode_mono, meter};

const RATE: u32 = 22_050;

fn fixture(name: &str) -> PathBuf {
    PathBuf::from(env!("CARGO_MANIFEST_DIR"))
        .join("../../fixtures")
        .join(name)
}

fn load(name: &str) -> Vec<f32> {
    decode_mono(&fixture(name), RATE).expect("décodage de la fixture")
}

fn rms(samples: &[f32]) -> f64 {
    let sum: f64 = samples.iter().map(|value| (*value as f64).powi(2)).sum();
    (sum / samples.len() as f64).sqrt()
}

#[test]
fn decode_sine_440_mono() {
    let samples = load("sine_440.wav");
    let expected = 2.0 * RATE as f64;
    assert!(
        (samples.len() as f64 - expected).abs() <= 2.0,
        "longueur {} au lieu de {}",
        samples.len(),
        expected
    );
    let value = rms(&samples);
    assert!((0.2..0.5).contains(&value), "rms {value}");
}

#[test]
fn decode_resamples_to_requested_rate() {
    let samples = decode_mono(&fixture("sine_440.wav"), 44_100).expect("décodage");
    let expected = 2.0 * 44_100.0;
    assert!(
        (samples.len() as f64 - expected).abs() <= 4.0,
        "longueur {} au lieu de {}",
        samples.len(),
        expected
    );
    // Le rééchantillonnage conserve l'énergie du signal.
    let value = rms(&samples);
    assert!((0.2..0.5).contains(&value), "rms {value}");
}

#[test]
fn decode_missing_file_errors() {
    let error = decode_mono(&fixture("absent.wav"), RATE);
    assert!(error.is_err());
}

#[test]
fn beats_click_120() {
    let samples = load("click_120.wav");
    let beats = beat_times(&samples, RATE).expect("beats détectés");
    assert!(beats[0] < 0.1, "premier beat à {}", beats[0]);
    assert!(
        (38..=42).contains(&beats.len()),
        "nombre de beats inattendu : {}",
        beats.len()
    );
    for interval in beats.windows(2).map(|pair| pair[1] - pair[0]) {
        assert!(
            (interval - 0.5).abs() <= 0.05,
            "intervalle de {interval} s au lieu de 0,5 s"
        );
    }
}

#[test]
fn beats_click_three() {
    let samples = load("click_three.wav");
    let beats = beat_times(&samples, RATE).expect("beats détectés");
    assert!(beats[0] < 0.1, "premier beat à {}", beats[0]);
    for interval in beats.windows(2).map(|pair| pair[1] - pair[0]) {
        assert!(
            (interval - 0.5).abs() <= 0.05,
            "intervalle de {interval} s au lieu de 0,5 s"
        );
    }
}

#[test]
fn meter_click_120_is_four() {
    let samples = load("click_120.wav");
    assert_eq!(meter(&samples, RATE), 4);
}

#[test]
fn meter_click_three_is_three() {
    let samples = load("click_three.wav");
    assert_eq!(meter(&samples, RATE), 3);
}

#[test]
fn too_short_audio_has_no_beats() {
    let samples = load("click_120.wav");
    let short = &samples[..(RATE as usize) / 2];
    assert!(beat_times(short, RATE).is_none());
    // La mesure retombe sur 4 par défaut.
    assert_eq!(meter(short, RATE), 4);
}

#[test]
fn silence_has_no_beats() {
    let silence = vec![0.0_f32; 2 * RATE as usize];
    assert!(beat_times(&silence, RATE).is_none());
    assert_eq!(meter(&silence, RATE), 4);
}

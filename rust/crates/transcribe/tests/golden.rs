//! Tests d'or de la transcription : comparaison avec les sorties du moteur
//! Python de référence (`rust/fixtures/expected_*_notes.json`).
//!
//! Les instants de référence sont ceux du MIDI écrit par Python, donc
//! quantifiés au tick (0,5/220 s) : les tolérances tiennent compte de ce
//! décalage d'arrondi.

use std::path::PathBuf;

use auto_sheet_model::MidiNote;
use auto_sheet_transcribe::transcribe;
use serde_json::Value;

fn fixture(name: &str) -> PathBuf {
    PathBuf::from(env!("CARGO_MANIFEST_DIR"))
        .join("../../fixtures")
        .join(name)
}

/// Lit un WAV mono PCM 16 bits ou flottant 32 bits et retourne (samples, taux).
fn read_wav(path: &PathBuf) -> (Vec<f32>, u32) {
    let data = std::fs::read(path)
        .unwrap_or_else(|error| panic!("lecture de {} : {error}", path.display()));
    assert_eq!(&data[0..4], b"RIFF", "en-tête RIFF attendu");
    assert_eq!(&data[8..12], b"WAVE", "en-tête WAVE attendu");
    let mut offset = 12;
    let mut sample_rate = 0;
    let mut channels = 1u16;
    let mut bits = 16u16;
    let mut format = 1u16;
    let mut samples: Vec<f32> = Vec::new();
    while offset + 8 <= data.len() {
        let id = data[offset..offset + 4].to_vec();
        let size = u32::from_le_bytes(data[offset + 4..offset + 8].try_into().unwrap()) as usize;
        let body = offset + 8;
        match id.as_slice() {
            b"fmt " => {
                format = u16::from_le_bytes(data[body..body + 2].try_into().unwrap());
                channels = u16::from_le_bytes(data[body + 2..body + 4].try_into().unwrap());
                sample_rate = u32::from_le_bytes(data[body + 4..body + 8].try_into().unwrap());
                bits = u16::from_le_bytes(data[body + 14..body + 16].try_into().unwrap());
            }
            b"data" => {
                let payload = &data[body..(body + size).min(data.len())];
                samples = match (format, bits) {
                    (3, 32) => payload
                        .chunks_exact(4)
                        .map(|chunk| f32::from_le_bytes(chunk.try_into().unwrap()))
                        .collect(),
                    (_, 16) => payload
                        .chunks_exact(2)
                        .map(|chunk| {
                            i16::from_le_bytes(chunk.try_into().unwrap()) as f32 / i16::MAX as f32
                        })
                        .collect(),
                    (format, bits) => panic!("format WAV non géré : {format}, {bits} bits"),
                };
            }
            _ => {}
        }
        offset = body + size + (size % 2);
    }
    if channels > 1 {
        samples = samples
            .chunks_exact(channels as usize)
            .map(|frame| frame.iter().sum::<f32>() / channels as f32)
            .collect();
    }
    (samples, sample_rate)
}

fn transcribe_fixture(name: &str) -> Vec<MidiNote> {
    let path = fixture(name);
    let (samples, sample_rate) = read_wav(&path);
    transcribe(&samples, sample_rate)
        .unwrap_or_else(|error| panic!("transcription de {name} : {error}"))
}

fn expected(name: &str) -> Vec<MidiNote> {
    let raw = std::fs::read_to_string(fixture(name))
        .unwrap_or_else(|error| panic!("lecture de {name} : {error}"));
    let parsed: Value =
        serde_json::from_str(&raw).unwrap_or_else(|error| panic!("JSON de {name} : {error}"));
    parsed
        .as_array()
        .expect("tableau JSON attendu")
        .iter()
        .map(|note| MidiNote {
            start: note["start"].as_f64().expect("start"),
            end: note["end"].as_f64().expect("end"),
            pitch: note["pitch"].as_i64().expect("pitch") as i32,
        })
        .collect()
}

fn describe(notes: &[MidiNote]) -> String {
    notes
        .iter()
        .map(|note| format!("{}@{:.3}-{:.3}", note.pitch, note.start, note.end))
        .collect::<Vec<_>>()
        .join(", ")
}

/// Vérifie qu'une note de référence a un équivalent proche dans la sortie.
fn assert_matches_reference(found: &[MidiNote], reference: &[MidiNote]) {
    for note in reference {
        let candidate = found.iter().find(|candidate| {
            candidate.pitch == note.pitch
                && (candidate.start - note.start).abs() < 0.02
                && (candidate.end - note.end).abs() < 0.05
        });
        assert!(
            candidate.is_some(),
            "pas d'équivalent pour {}@{:.3}-{:.3} dans [{}]",
            note.pitch,
            note.start,
            note.end,
            describe(found)
        );
    }
}

#[test]
fn sine_440_gives_la4() {
    let notes = transcribe_fixture("sine_440.wav");
    let reference = expected("expected_sine_440_notes.json");

    let pitches: Vec<i32> = notes.iter().map(|note| note.pitch).collect();
    assert_eq!(
        pitches,
        vec![69],
        "La4 attendu seul, obtenu [{}]",
        describe(&notes)
    );
    assert!(
        notes[0].start < 0.15,
        "start {:.3} s, attendu < 0,15 s",
        notes[0].start
    );
    assert_matches_reference(&notes, &reference);
}

#[test]
fn guitar_chord_gives_e_a_d() {
    let notes = transcribe_fixture("guitar_chord.wav");
    let reference = expected("expected_guitar_chord_notes.json");

    let mut pitches: Vec<i32> = notes.iter().map(|note| note.pitch).collect();
    pitches.sort_unstable();
    pitches.dedup();
    assert_eq!(
        pitches,
        vec![40, 45, 50],
        "hauteurs Mi2/La2/Ré3 attendues, obtenu [{}]",
        describe(&notes)
    );

    for pitch in [40, 45, 50] {
        let earliest = notes
            .iter()
            .filter(|note| note.pitch == pitch)
            .map(|note| note.start)
            .fold(f64::INFINITY, f64::min);
        assert!(earliest.is_finite(), "hauteur {pitch} absente");
        assert!(
            earliest < 0.2,
            "hauteur {pitch} démarre à {earliest:.3} s, attendu < 0,2 s"
        );
    }

    // La référence donne le Mi2 en deux segments : on tolère 1 ou 2 notes.
    let count_40 = notes.iter().filter(|note| note.pitch == 40).count();
    assert!(
        (1..=2).contains(&count_40),
        "note 40 présente {count_40} fois, attendu 1 ou 2"
    );

    assert_matches_reference(&notes, &reference);
}

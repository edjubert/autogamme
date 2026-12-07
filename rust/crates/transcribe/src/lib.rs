//! Transcription audio -> notes MIDI avec Basic Pitch (modèle ONNX embarqué).
//!
//! Le modèle `nmp.onnx` (Basic Pitch ICASSP 2022, Apache 2.0) doit être copié
//! dans `assets/` et embarqué avec include_bytes!. Le prétraitement reproduit
//! le HCQT de Basic Pitch (3 harmoniques, 264 bins, fenêtre 43844 échantillons
//! à 22050 Hz) ; voir la référence Python dans src/auto_sheet/transcribe.py et
//! l'implémentation TypeScript spotify/basic-pitch-ts. Sortie : note events
//! (start, end, pitch) avec onset/frame thresholds 0.5/0.3 et longueur
//! minimale 58 ms.

use anyhow::Result;
use auto_sheet_model::MidiNote;

/// Transcrit un signal mono en notes MIDI.
pub fn transcribe(samples: &[f32], sample_rate: u32) -> Result<Vec<MidiNote>> {
    let _ = (samples, sample_rate);
    todo!("HCQT + inférence ONNX + note events")
}

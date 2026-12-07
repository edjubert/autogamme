//! Décodage audio, suivi de tempo et estimation de la mesure.
//!
//! - decode_mono : décode un fichier (wav/mp3/...) en mono f32 au taux demandé
//!   (rééchantillonnage simple accepté, qualité suffisante pour l'analyse).
//! - beat_times : équivalent de librosa.beat.beat_track (onset strength + suivi
//!   dynamique) ; retourne None si l'audio est trop court ou silencieux.
//! - meter : 2, 3 ou 4 temps par mesure par concentration des accents
//!   beat-synchrones (seuil : préférence légère pour 4).

use std::path::Path;

use anyhow::Result;

/// Décode un fichier audio en mono f32 au taux demandé.
pub fn decode_mono(path: &Path, sample_rate: u32) -> Result<Vec<f32>> {
    let _ = (path, sample_rate);
    todo!("décodage via symphonia")
}

/// Instants des beats détectés (secondes).
pub fn beat_times(samples: &[f32], sample_rate: u32) -> Option<Vec<f64>> {
    let _ = (samples, sample_rate);
    todo!("suivi de tempo (onset strength + DP)")
}

/// Nombre de temps par mesure estimé (2, 3 ou 4).
pub fn meter(samples: &[f32], sample_rate: u32) -> u8 {
    let _ = (samples, sample_rate);
    todo!("estimation de la mesure")
}

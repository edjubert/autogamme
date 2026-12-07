import Foundation

struct Settings: Codable {
    var enginePath: String
    var defaultTuningId: String
}

/// Chapitre d'une vidéo, tel que listé par `auto_sheet --chapters <URL>`.
struct Chapter: Identifiable, Codable, Hashable {
    var index: Int
    var title: String
    /// Début du chapitre dans la source, en secondes.
    var start: Double
    /// Fin du chapitre dans la source, en secondes.
    var end: Double
    /// Chemin absolu de la vignette JPEG, renseigné par `--thumbnails`.
    var thumbnail: String?

    var id: Int { index }

    var duration: Double { max(0, end - start) }

    /// Durée au format mm:ss.
    var durationLabel: String {
        let total = Int(duration)
        return String(format: "%02d:%02d", total / 60, total % 60)
    }
}

/// Avancement d'une génération, chapitre par chapitre.
struct GenerationProgress: Equatable {
    /// Chapitres terminés, réussis ou non.
    var done: Int
    var total: Int
}

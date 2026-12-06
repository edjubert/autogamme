import Foundation

struct Tuning: Identifiable, Codable, Hashable {
    var id: String
    var name: String
    /// Hauteurs MIDI des 6 cordes, de la plus grave à la plus aiguë.
    var stringPitches: [Int]
}

enum Tunings {
    static let standard = Tuning(
        id: "standard",
        name: "Classique (EADGBE)",
        stringPitches: [40, 45, 50, 55, 59, 64]
    )
}

enum NoteName {
    private static let names = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]

    static func midi(from name: String) -> Int? {
        let normalized = name.trimmingCharacters(in: .whitespaces).uppercased()
        let candidates = names.filter { normalized.hasPrefix($0) }.sorted { $0.count > $1.count }
        guard let base = candidates.first else { return nil }
        guard let octave = Int(normalized.dropFirst(base.count)), octave >= 0, octave <= 9 else { return nil }
        return (octave + 1) * 12 + names.firstIndex(of: base)!
    }

    static func name(from midi: Int) -> String {
        let index = ((midi % 12) + 12) % 12
        return names[index] + String(midi / 12 - 1)
    }
}

struct ManifestFiles: Codable {
    var audio: String
    var midi: String
    var musicxml: String
    var tab: String
    var svg: String?
    var tabPdf: String?
}

/// Manifeste écrit par le CLI Python dans chaque dossier de génération.
struct Manifest: Codable {
    var source: String
    var title: String
    var createdAt: String
    var files: ManifestFiles
    var cellMs: Double
    var noteCount: Int
}

struct Generation: Identifiable, Codable {
    var id: UUID
    /// Nom du dossier dans Application Support/auto_sheet/generations/.
    var dirName: String
    var manifest: Manifest
    var tuningId: String
    var favorite: Bool
    var createdAt: Date
}

struct Settings: Codable {
    var enginePath: String
    var defaultTuningId: String
}

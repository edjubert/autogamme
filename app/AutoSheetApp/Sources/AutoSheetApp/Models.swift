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
        let normalized = name.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let note = normalized.dropFirst().first == "#" ? normalized.prefix(2) : normalized.prefix(1)
        guard let pitch = names.firstIndex(of: String(note)),
              let octave = Int(normalized.dropFirst(note.count)), (-1...9).contains(octave) else { return nil }
        let midi = (octave + 1) * 12 + pitch
        return midi <= 127 ? midi : nil
    }

    static func name(from midi: Int) -> String {
        let index = ((midi % 12) + 12) % 12
        let octave = midi / 12 - (midi % 12 < 0 ? 2 : 1)
        return names[index] + String(octave)
    }
}

struct ManifestFiles: Codable, Equatable {
    var audio: String
    var midi: String
    /// MIDI de lecture fidèle à la partition écrite (cordes/frettes + accordage).
    var playback: String?
    var musicxml: String
    var tab: String
    var svg: String?
    var tabPdf: String?
    /// Document de tablature éditable (tablature.json).
    var tabJson: String?

    var requiredNames: [String] { [audio, midi, musicxml, tab] }
    var names: [String] { requiredNames + [playback, svg, tabPdf, tabJson].compactMap { $0 } }
}

/// Manifeste écrit par le CLI Python dans chaque dossier de génération.
struct Manifest: Codable, Equatable {
    var source: String
    var title: String
    var createdAt: String
    var files: ManifestFiles
    var cellMs: Double
    var noteCount: Int
    var bpm: Double?
    /// Carte de tempo locale (instants des beats, en secondes).
    var beats: [Double]?
    /// Hauteurs MIDI des 6 cordes utilisées pour la génération (grave -> aigu).
    var tuning: [Int]?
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

/// Chapitre d'une vidéo, tel que listé par `auto_sheet --chapters <URL>`.
struct Chapter: Identifiable, Codable, Hashable {
    var index: Int
    var title: String
    /// Début du chapitre dans la source, en secondes.
    var start: Double
    /// Fin du chapitre dans la source, en secondes.
    var end: Double

    var id: Int { index }

    var duration: Double { max(0, end - start) }

    /// Durée au format mm:ss.
    var durationLabel: String {
        let total = Int(duration)
        return String(format: "%02d:%02d", total / 60, total % 60)
    }
}


/// Document de tablature éditable (miroir de tablature.json côté moteur).
struct TabDocumentNote: Codable, Identifiable, Equatable {
    var cell: Int
    var string: Int
    var fret: Int
    var harmonic: Bool?

    var id: String { "\(cell)-\(string)" }
}

struct TabDocument: Codable {
    var tuning: [Int]
    var beatsPerBar: Int?
    var cellMs: Double?
    var beats: [Double]?
    var notes: [TabDocumentNote]
}

import Foundation

public struct Tuning: Identifiable, Codable, Hashable {
    public var id: String
    public var name: String
    /// Hauteurs MIDI des 6 cordes, de la plus grave à la plus aiguë.
    public var stringPitches: [Int]

    public init(id: String, name: String, stringPitches: [Int]) {
        self.id = id
        self.name = name
        self.stringPitches = stringPitches
    }
}

public enum Tunings {
    public static let standard = Tuning(
        id: "standard",
        name: "Classique (EADGBE)",
        stringPitches: [40, 45, 50, 55, 59, 64]
    )
}

public enum NoteName {
    private static let names = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]

    public static func midi(from name: String) -> Int? {
        let normalized = name.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let note = normalized.dropFirst().first == "#" ? normalized.prefix(2) : normalized.prefix(1)
        guard let pitch = names.firstIndex(of: String(note)),
              let octave = Int(normalized.dropFirst(note.count)), (-1...9).contains(octave) else { return nil }
        let midi = (octave + 1) * 12 + pitch
        return midi <= 127 ? midi : nil
    }

    public static func name(from midi: Int) -> String {
        let index = ((midi % 12) + 12) % 12
        let octave = midi / 12 - (midi % 12 < 0 ? 2 : 1)
        return names[index] + String(octave)
    }
}

public struct ManifestFiles: Codable, Equatable {
    public var audio: String
    public var midi: String
    /// MIDI de lecture fidèle à la partition écrite (cordes/frettes + accordage).
    public var playback: String?
    public var musicxml: String
    public var tab: String
    public var svg: String?
    public var tabPdf: String?
    /// Document de tablature éditable (tablature.json).
    public var tabJson: String?
    /// Partition MusicXML de la tablature (clé TAB, cordes/frettes).
    public var tabMusicxml: String?
    /// Rendu SVG de la tablature.
    public var tabSvg: String?

    public init(
        audio: String,
        midi: String,
        playback: String? = nil,
        musicxml: String,
        tab: String,
        svg: String? = nil,
        tabPdf: String? = nil,
        tabJson: String? = nil,
        tabMusicxml: String? = nil,
        tabSvg: String? = nil
    ) {
        self.audio = audio
        self.midi = midi
        self.playback = playback
        self.musicxml = musicxml
        self.tab = tab
        self.svg = svg
        self.tabPdf = tabPdf
        self.tabJson = tabJson
        self.tabMusicxml = tabMusicxml
        self.tabSvg = tabSvg
    }

    public var requiredNames: [String] { [audio, midi, musicxml, tab] }
    public var names: [String] {
        requiredNames + [playback, svg, tabPdf, tabJson, tabMusicxml, tabSvg].compactMap { $0 }
    }
}

/// Manifeste écrit par le CLI Python dans chaque dossier de génération.
public struct Manifest: Codable, Equatable {
    public var source: String
    public var title: String
    public var createdAt: String
    public var files: ManifestFiles
    public var cellMs: Double
    public var noteCount: Int
    public var bpm: Double?
    /// Carte de tempo locale (instants des beats, en secondes).
    public var beats: [Double]?
    /// Hauteurs MIDI des 6 cordes utilisées pour la génération (grave -> aigu).
    public var tuning: [Int]?

    public init(
        source: String,
        title: String,
        createdAt: String,
        files: ManifestFiles,
        cellMs: Double,
        noteCount: Int,
        bpm: Double? = nil,
        beats: [Double]? = nil,
        tuning: [Int]? = nil
    ) {
        self.source = source
        self.title = title
        self.createdAt = createdAt
        self.files = files
        self.cellMs = cellMs
        self.noteCount = noteCount
        self.bpm = bpm
        self.beats = beats
        self.tuning = tuning
    }
}

public struct Generation: Identifiable, Codable {
    public var id: UUID
    /// Nom du dossier dans Application Support/auto_sheet/generations/.
    public var dirName: String
    public var manifest: Manifest
    public var tuningId: String
    public var favorite: Bool
    public var createdAt: Date

    public init(
        id: UUID,
        dirName: String,
        manifest: Manifest,
        tuningId: String,
        favorite: Bool,
        createdAt: Date
    ) {
        self.id = id
        self.dirName = dirName
        self.manifest = manifest
        self.tuningId = tuningId
        self.favorite = favorite
        self.createdAt = createdAt
    }
}

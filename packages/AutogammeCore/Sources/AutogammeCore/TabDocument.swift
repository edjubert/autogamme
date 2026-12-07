import Foundation

/// Note d'une case de tablature : une corde porte au plus une note par case.
public struct TabDocumentNote: Codable, Identifiable, Equatable {
    public var cell: Int
    public var string: Int
    public var fret: Int
    public var harmonic: Bool?

    public init(cell: Int, string: Int, fret: Int, harmonic: Bool? = false) {
        self.cell = cell
        self.string = string
        self.fret = fret
        self.harmonic = harmonic
    }

    /// Identité stable d'une case occupée (une note par case et par corde).
    public var id: String { "\(cell)-\(string)" }
}

/// Document de tablature éditable (miroir de tablature.json côté moteur).
public struct TabDocument: Codable, Equatable {
    public var tuning: [Int]
    public var beatsPerBar: Int?
    public var cellMs: Double?
    public var beats: [Double]?
    public var notes: [TabDocumentNote]

    public init(
        tuning: [Int],
        beatsPerBar: Int? = nil,
        cellMs: Double? = nil,
        beats: [Double]? = nil,
        notes: [TabDocumentNote] = []
    ) {
        self.tuning = tuning
        self.beatsPerBar = beatsPerBar
        self.cellMs = cellMs
        self.beats = beats
        self.notes = notes
    }
}

import Foundation

/// One note in an editable tablature: a grid cell, a string, and a fret.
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

    public var id: String { "\(cell)-\(string)" }
}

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

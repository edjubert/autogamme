import AutogammeCore
import CoreGraphics

/// Geometry of the guitar neck: string rows, fret columns, markers, and the
/// horizontal offset that centers a fret in the viewport.
struct NeckLayout: Equatable {
    let stringCount: Int
    let fretCount: Int
    let fretWidth: CGFloat
    let rowGap: CGFloat

    static let minimumFretWidth: CGFloat = 34
    static let maximumFretWidth: CGFloat = 56
    static let defaultFretCount = 19
    static let extendedFretCount = 24
    static let labelWidth: CGFloat = 54
    static let minimumRowGap: CGFloat = 18
    static let maximumRowGap: CGFloat = 40
    static let topInset: CGFloat = 18
    static let bottomInset: CGFloat = 16
    static let markerFrets: Set<Int> = [3, 5, 7, 9, 12, 15, 17, 19, 24]

    static func fretCount(forMaximumFret maximum: Int) -> Int {
        max(maximum, 0) > defaultFretCount ? extendedFretCount : defaultFretCount
    }

    init(stringCount: Int, fretCount: Int, available: CGSize = .zero) {
        let strings = max(stringCount, 1)
        let frets = max(fretCount, 1)
        self.stringCount = strings
        self.fretCount = frets
        let usableWidth = available.width - Self.labelWidth
        let expandedWidth = usableWidth > 0 ? (usableWidth / CGFloat(frets)).rounded(.down) : 0
        fretWidth = min(max(expandedWidth, Self.minimumFretWidth), Self.maximumFretWidth)
        let usableHeight = available.height - Self.topInset - Self.bottomInset
        let expandedGap = strings > 1 ? (usableHeight / CGFloat(strings - 1)).rounded(.down) : 0
        rowGap = min(max(expandedGap, Self.minimumRowGap), Self.maximumRowGap)
    }

    var nutX: CGFloat { Self.labelWidth }

    var width: CGFloat { nutX + CGFloat(fretCount) * fretWidth }

    var height: CGFloat { Self.topInset + CGFloat(stringCount - 1) * rowGap + Self.bottomInset }

    var noteDiameter: CGFloat { min(26, max(14, rowGap), max(14, fretWidth - 12)) }

    var glyphSize: CGFloat { noteDiameter * 0.58 }

    var labelX: CGFloat { Self.labelWidth * 0.26 }

    var openNoteOffset: CGFloat { noteDiameter / 2 + 3 }

    func clampedFret(_ fret: Int) -> Int { min(max(fret, 0), fretCount) }

    func clampedString(_ string: Int) -> Int { min(max(string, 0), stringCount - 1) }

    func fretLineX(_ fret: Int) -> CGFloat { nutX + CGFloat(clampedFret(fret)) * fretWidth }

    func fretCellCenter(_ fret: Int) -> CGFloat {
        let fret = clampedFret(fret)
        guard fret > 0 else { return nutX - openNoteOffset }
        return nutX + (CGFloat(fret) - 0.5) * fretWidth
    }

    func stringY(_ string: Int) -> CGFloat {
        Self.topInset + CGFloat(stringCount - 1 - clampedString(string)) * rowGap
    }

    func notePoint(fret: Int, string: Int) -> CGPoint {
        CGPoint(x: fretCellCenter(fret), y: stringY(string))
    }

    func gapY(between lower: Int, and upper: Int) -> CGFloat {
        (stringY(lower) + stringY(upper)) / 2
    }

    func lineWidth(forString string: Int) -> CGFloat {
        guard stringCount > 1 else { return 1.5 }
        let ratio = CGFloat(stringCount - 1 - clampedString(string)) / CGFloat(stringCount - 1)
        return 1 + ratio * 1.1
    }

    func offset(centeringFret fret: Int, viewportWidth: CGFloat) -> CGFloat {
        guard viewportWidth > 0 else { return 0 }
        let maximum = max(0, width - viewportWidth)
        let centered = fretCellCenter(fret) - viewportWidth / 2
        return min(max(centered, 0), maximum)
    }

    func hasMarker(at fret: Int) -> Bool {
        fret >= 1 && fret <= fretCount && Self.markerFrets.contains(fret)
    }

    func isDoubleMarker(at fret: Int) -> Bool { fret == 12 || fret == 24 }

    func markerY(at fret: Int) -> [CGFloat] {
        guard hasMarker(at: fret) else { return [] }
        guard isDoubleMarker(at: fret), stringCount >= 4 else {
            return [gapY(between: stringCount / 2, and: stringCount / 2 - 1)]
        }
        return [
            gapY(between: 1, and: 2),
            gapY(between: stringCount - 3, and: stringCount - 2),
        ]
    }
}

enum NeckDisplayMode: String, CaseIterable, Identifiable {
    case wholeSong = "Tout le morceau"
    case currentPosition = "Position courante"

    var id: String { rawValue }
}

enum NeckWindow {
    static let radius = 12

    static func cellRange(around cell: Int, radius: Int = radius) -> ClosedRange<Int> {
        max(cell - radius, 0)...max(cell + radius, 0)
    }

    static func notes(
        _ notes: [TabDocumentNote], mode: NeckDisplayMode, cursorCell: Int?
    ) -> [TabDocumentNote] {
        guard mode == .currentPosition, let cursorCell else { return notes }
        let range = cellRange(around: cursorCell)
        return notes.filter { range.contains($0.cell) }
    }

    static func focusFret(_ notes: [TabDocumentNote], cursorCell: Int?) -> Int? {
        guard let cursorCell else { return nil }
        let frets = notes.lazy.filter { $0.cell == cursorCell }.map(\.fret)
        guard let lowest = frets.min(), let highest = frets.max() else { return nil }
        return (lowest + highest) / 2
    }

    static func dots(_ notes: [TabDocumentNote], cursorCell: Int?) -> NeckDots {
        var past: Set<NeckPosition> = []
        var active: Set<NeckPosition> = []
        for note in notes {
            let position = NeckPosition(string: note.string, fret: note.fret)
            if note.cell == cursorCell {
                active.insert(position)
            } else {
                past.insert(position)
            }
        }
        past.subtract(active)
        return NeckDots(
            past: past.sorted(),
            active: active.sorted()
        )
    }
}

struct NeckPosition: Hashable, Comparable {
    let string: Int
    let fret: Int

    static func < (lhs: NeckPosition, rhs: NeckPosition) -> Bool {
        (lhs.string, lhs.fret) < (rhs.string, rhs.fret)
    }
}

struct NeckDots: Equatable {
    var past: [NeckPosition]
    var active: [NeckPosition]
}

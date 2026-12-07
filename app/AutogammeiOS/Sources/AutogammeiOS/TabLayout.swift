import AutogammeCore
import CoreGraphics
import Foundation

/// Chooses the number of tablature cells that fit the available width and the
/// scale that fills the system exactly.
enum TabLayout {
    static let cellsPerBeat = 4

    static let minimumCellWidth: CGFloat = 20

    static let minCellsPerSystem = 8

    static let pagePadding: CGFloat = 8

    static let systemSpacing: CGFloat = 20

    static func cellsPerBar(beatsPerBar: Int?) -> Int {
        max(beatsPerBar ?? 4, 1) * cellsPerBeat
    }

    static func cellsPerSystem(forWidth width: CGFloat, beatsPerBar: Int?) -> Int {
        let bar = cellsPerBar(beatsPerBar: beatsPerBar)
        let smallestScale = minimumCellWidth / TabSystemLayout.baseCellWidth
        let usable = max(width, 0) / smallestScale - TabSystemLayout.baseLabelWidth
        let fitting = max(Int((usable / TabSystemLayout.baseCellWidth).rounded(.down)), 0)
        let wholeBars = fitting / bar * bar
        return max(minCellsPerSystem, wholeBars)
    }

    static func systems(lastCell: Int, cellsPerSystem: Int) -> [Int] {
        let cells = max(cellsPerSystem, 1)
        let needed = min(max(lastCell + 1, 1), TabDocumentEditor.maxCell + 1)
        let count = max(Int((Double(needed) / Double(cells)).rounded(.up)), 1)
        return (0..<count).map { $0 * cells }
    }

    static func systemLayout(
        firstCell: Int,
        cellsPerSystem: Int,
        beatsPerBar: Int?,
        stringCount: Int,
        width: CGFloat
    ) -> TabSystemLayout {
        let cells = max(cellsPerSystem, 1)
        let base = TabSystemLayout.baseLabelWidth + CGFloat(cells) * TabSystemLayout.baseCellWidth
        return TabSystemLayout(
            firstCell: firstCell,
            cellCount: cells,
            cellsPerBar: cellsPerBar(beatsPerBar: beatsPerBar),
            stringCount: max(stringCount, 1),
            scale: max(width, 1) / base
        )
    }
}

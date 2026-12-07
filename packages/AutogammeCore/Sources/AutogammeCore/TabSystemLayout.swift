import CoreGraphics
import Foundation

/// Geometry of one tablature system: cell positions, string rows, and labels
/// for a fixed number of cells.
public struct TabSystemLayout {
    public let firstCell: Int
    public let cellCount: Int
    public let cellsPerBar: Int
    public let stringCount: Int
    public let scale: CGFloat

    public static let baseCellWidth: CGFloat = 24
    public static let baseRowHeight: CGFloat = 13
    public static let baseLabelWidth: CGFloat = 26
    public static let baseTopInset: CGFloat = 22
    public static let baseBottomInset: CGFloat = 12

    public init(firstCell: Int, cellCount: Int, cellsPerBar: Int, stringCount: Int, scale: CGFloat) {
        self.firstCell = firstCell
        self.cellCount = cellCount
        self.cellsPerBar = cellsPerBar
        self.stringCount = stringCount
        self.scale = scale
    }

    public var cellWidth: CGFloat { Self.baseCellWidth * scale }
    public var rowHeight: CGFloat { Self.baseRowHeight * scale }
    public var labelWidth: CGFloat { Self.baseLabelWidth * scale }
    public var topInset: CGFloat { Self.baseTopInset * scale }
    public var glyphSize: CGFloat { 10.5 * scale }
    public var width: CGFloat { labelWidth + CGFloat(cellCount) * cellWidth }

    public var height: CGFloat {
        topInset + CGFloat(max(stringCount - 1, 0)) * rowHeight + Self.baseBottomInset * scale
    }

    public func rowY(_ row: Int) -> CGFloat { topInset + CGFloat(row) * rowHeight }

    public func row(forString string: Int) -> Int { max(stringCount - 1 - string, 0) }

    public func y(forString string: Int) -> CGFloat { rowY(row(forString: string)) }

    public func cellStart(_ cell: Int) -> CGFloat { labelWidth + CGFloat(cell - firstCell) * cellWidth }

    public func cellCenter(_ cell: Int) -> CGFloat { cellStart(cell) + cellWidth / 2 }

    public func cell(atX x: CGFloat) -> Int {
        let offset = Int(((x - labelWidth) / cellWidth).rounded(.down))
        return firstCell + min(max(offset, 0), max(cellCount - 1, 0))
    }

    public func string(atY y: CGFloat) -> Int {
        guard stringCount > 0 else { return 0 }
        let row = Int(((y - topInset) / rowHeight).rounded())
        return stringCount - 1 - min(max(row, 0), stringCount - 1)
    }

    public func noteRect(cell: Int, string: Int) -> CGRect {
        CGRect(
            x: cellStart(cell),
            y: y(forString: string) - rowHeight / 2,
            width: cellWidth,
            height: rowHeight
        )
    }
}

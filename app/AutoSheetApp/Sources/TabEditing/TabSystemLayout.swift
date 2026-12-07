import CoreGraphics
import Foundation

/// Géométrie d'un système de tablature (deux mesures), en points.
///
/// Les rangées sont comptées de haut en bas : la rangée 0 est la corde la plus
/// aiguë, alors que l'accordage indexe les cordes de la plus grave à la plus
/// aiguë. La conversion est faite ici pour que le dessin et les zones
/// cliquables partagent exactement les mêmes repères.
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

    /// Ordonnée du trait d'une rangée.
    public func rowY(_ row: Int) -> CGFloat { topInset + CGFloat(row) * rowHeight }

    /// Rangée affichée d'une corde de l'accordage.
    public func row(forString string: Int) -> Int { max(stringCount - 1 - string, 0) }

    public func y(forString string: Int) -> CGFloat { rowY(row(forString: string)) }

    public func cellStart(_ cell: Int) -> CGFloat { labelWidth + CGFloat(cell - firstCell) * cellWidth }

    public func cellCenter(_ cell: Int) -> CGFloat { cellStart(cell) + cellWidth / 2 }

    /// Case la plus proche d'une abscisse, bornée au système.
    public func cell(atX x: CGFloat) -> Int {
        let offset = Int(((x - labelWidth) / cellWidth).rounded(.down))
        return firstCell + min(max(offset, 0), max(cellCount - 1, 0))
    }

    /// Corde la plus proche d'une ordonnée, bornée à l'accordage.
    public func string(atY y: CGFloat) -> Int {
        guard stringCount > 0 else { return 0 }
        let row = Int(((y - topInset) / rowHeight).rounded())
        return stringCount - 1 - min(max(row, 0), stringCount - 1)
    }

    /// Rectangle cliquable d'une note, centré sur le croisement corde / case.
    public func noteRect(cell: Int, string: Int) -> CGRect {
        CGRect(
            x: cellStart(cell),
            y: y(forString: string) - rowHeight / 2,
            width: cellWidth,
            height: rowHeight
        )
    }
}

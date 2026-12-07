import AutogammeCore
import CoreGraphics
import Foundation

/// Découpe de la tablature en systèmes selon la largeur disponible.
///
/// La tablature n'est plus réduite pour tenir sur une page A4 : le nombre de
/// cases par système suit la largeur de la vue, et l'échelle du système remplit
/// exactement cette largeur. Une case ne descend pas sous `minimumCellWidth`
/// tant que la largeur le permet, et le découpage tombe sur une mesure entière
/// pour ne pas couper une mesure en deux.
enum TabLayout {
    /// Cases par temps, comme la grille du moteur (`TabGrid.cellsPerBeat`).
    static let cellsPerBeat = 4

    /// Largeur minimale d'une case, en points.
    static let minimumCellWidth: CGFloat = 20

    /// Nombre minimal de cases par système, même sur une largeur étroite.
    static let minCellsPerSystem = 8

    /// Marge laissée de chaque côté du défilement.
    static let pagePadding: CGFloat = 8

    /// Espace vertical entre deux systèmes.
    static let systemSpacing: CGFloat = 20

    /// Cases d'une mesure : quatre cases par temps.
    static func cellsPerBar(beatsPerBar: Int?) -> Int {
        max(beatsPerBar ?? 4, 1) * cellsPerBeat
    }

    /// Cases affichables sur un système pour une largeur donnée.
    ///
    /// La largeur est convertie en nombre de cases à l'échelle qui garde une
    /// case à `minimumCellWidth`, puis arrondie au nombre entier de mesures
    /// inférieur. En dessous de `minCellsPerSystem`, on garde ce minimum : les
    /// cases rétrécissent plutôt que de casser la grille.
    static func cellsPerSystem(forWidth width: CGFloat, beatsPerBar: Int?) -> Int {
        let bar = cellsPerBar(beatsPerBar: beatsPerBar)
        let smallestScale = minimumCellWidth / TabSystemLayout.baseCellWidth
        let usable = max(width, 0) / smallestScale - TabSystemLayout.baseLabelWidth
        let fitting = max(Int((usable / TabSystemLayout.baseCellWidth).rounded(.down)), 0)
        let wholeBars = fitting / bar * bar
        return max(minCellsPerSystem, wholeBars)
    }

    /// Première case de chaque système, jusqu'à la dernière note du document.
    static func systems(lastCell: Int, cellsPerSystem: Int) -> [Int] {
        let cells = max(cellsPerSystem, 1)
        let needed = min(max(lastCell + 1, 1), TabDocumentEditor.maxCell + 1)
        let count = max(Int((Double(needed) / Double(cells)).rounded(.up)), 1)
        return (0..<count).map { $0 * cells }
    }

    /// Géométrie d'un système, mise à l'échelle pour remplir `width`.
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

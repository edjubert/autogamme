import AutogammeCore
import CoreGraphics

/// Géométrie du manche dessiné au Canvas : sillet à gauche, cordes
/// horizontales, frettes verticales.
///
/// Les cordes sont indexées comme l'accordage : 0 désigne la plus grave,
/// dessinée en bas. La frette `n` occupe la bande entre les lignes `n - 1` et
/// `n`, la frette 0 étant le sillet (corde à vide).
struct NeckLayout: Equatable {
    let stringCount: Int
    let fretCount: Int
    let fretWidth: CGFloat
    let rowGap: CGFloat

    /// Largeur minimale d'une case de frette, pour rester lisible.
    static let minimumFretWidth: CGFloat = 34
    /// Au-delà, un manche étiré sur une fenêtre très large perd sa lisibilité.
    static let maximumFretWidth: CGFloat = 56
    /// Frettes dessinées par défaut, et pour un morceau qui monte plus haut.
    static let defaultFretCount = 19
    static let extendedFretCount = 24
    /// Marge gauche des libellés d'accordage, devant le sillet. Elle accueille
    /// aussi les notes à vide, posées juste avant le sillet.
    static let labelWidth: CGFloat = 54
    static let minimumRowGap: CGFloat = 18
    static let maximumRowGap: CGFloat = 40
    static let topInset: CGFloat = 18
    static let bottomInset: CGFloat = 16
    /// Frettes repérées, 12 et 24 portant deux points.
    static let markerFrets: Set<Int> = [3, 5, 7, 9, 12, 15, 17, 19, 24]

    /// Nombre de frettes à dessiner : 19 par défaut, 24 dès qu'une note du
    /// morceau monte au-delà.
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

    /// Diamètre d'une pastille de note : il suit la hauteur des cordes et la
    /// largeur des cases pour que deux frettes voisines ne se touchent pas.
    var noteDiameter: CGFloat { min(26, max(14, rowGap), max(14, fretWidth - 12)) }

    var glyphSize: CGFloat { noteDiameter * 0.58 }

    /// Abscisse du libellé d'accordage d'une corde, à gauche du sillet.
    var labelX: CGFloat { Self.labelWidth * 0.26 }

    /// Écart entre le sillet et le centre d'une note à vide : la pastille ne
    /// mord ni sur le libellé, ni sur la première case.
    var openNoteOffset: CGFloat { noteDiameter / 2 + 3 }

    func clampedFret(_ fret: Int) -> Int { min(max(fret, 0), fretCount) }

    func clampedString(_ string: Int) -> Int { min(max(string, 0), stringCount - 1) }

    /// Abscisse d'une ligne de frette : 0 est le sillet.
    func fretLineX(_ fret: Int) -> CGFloat { nutX + CGFloat(clampedFret(fret)) * fretWidth }

    /// Abscisse du centre d'une case de frette. La corde à vide n'a pas de case :
    /// sa pastille se pose juste avant le sillet, comme sur une tablature.
    func fretCellCenter(_ fret: Int) -> CGFloat {
        let fret = clampedFret(fret)
        guard fret > 0 else { return nutX - openNoteOffset }
        return nutX + (CGFloat(fret) - 0.5) * fretWidth
    }

    /// Ordonnée d'une corde : la 0 est la plus grave, donc la plus basse.
    func stringY(_ string: Int) -> CGFloat {
        Self.topInset + CGFloat(stringCount - 1 - clampedString(string)) * rowGap
    }

    /// Point où se pose une note, au croisement de sa corde et de sa case.
    func notePoint(fret: Int, string: Int) -> CGPoint {
        CGPoint(x: fretCellCenter(fret), y: stringY(string))
    }

    /// Ordonnée entre deux cordes voisines, pour les repères de frette.
    func gapY(between lower: Int, and upper: Int) -> CGFloat {
        (stringY(lower) + stringY(upper)) / 2
    }

    /// Épaisseur de corde : décroissante de la grave vers l'aiguë.
    func lineWidth(forString string: Int) -> CGFloat {
        guard stringCount > 1 else { return 1.5 }
        let ratio = CGFloat(stringCount - 1 - clampedString(string)) / CGFloat(stringCount - 1)
        return 1 + ratio * 1.1
    }

    /// Décalage horizontal qui amène une frette au milieu de la vue, borné aux
    /// deux extrémités du manche. Zéro quand le manche tient en entier.
    func offset(centeringFret fret: Int, viewportWidth: CGFloat) -> CGFloat {
        guard viewportWidth > 0 else { return 0 }
        let maximum = max(0, width - viewportWidth)
        let centered = fretCellCenter(fret) - viewportWidth / 2
        return min(max(centered, 0), maximum)
    }

    func hasMarker(at fret: Int) -> Bool {
        fret >= 1 && fret <= fretCount && Self.markerFrets.contains(fret)
    }

    /// La frette 12 et la frette 24 portent deux points, de part et d'autre du
    /// milieu du manche.
    func isDoubleMarker(at fret: Int) -> Bool { fret == 12 || fret == 24 }

    /// Ordonnées des points d'un repère.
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

/// Notes affichées sur le manche : tout le morceau, ou la fenêtre autour de la
/// case courante.
enum NeckDisplayMode: String, CaseIterable, Identifiable {
    case wholeSong = "Tout le morceau"
    case currentPosition = "Position courante"

    var id: String { rawValue }
}

enum NeckWindow {
    /// Cases affichées de part et d'autre de la case courante.
    static let radius = 12

    static func cellRange(around cell: Int, radius: Int = radius) -> ClosedRange<Int> {
        max(cell - radius, 0)...max(cell + radius, 0)
    }

    /// Notes à dessiner. Sans case courante (lecteur arrêté, morceau encore en
    /// chargement), le mode fenêtré retombe sur le morceau entier : un manche
    /// vide n'apprendrait rien.
    static func notes(
        _ notes: [TabDocumentNote], mode: NeckDisplayMode, cursorCell: Int?
    ) -> [TabDocumentNote] {
        guard mode == .currentPosition, let cursorCell else { return notes }
        let range = cellRange(around: cursorCell)
        return notes.filter { range.contains($0.cell) }
    }

    /// Frette à ramener dans la vue : le milieu des notes de la case courante,
    /// pour qu'un accord étalé reste visible en entier.
    static func focusFret(_ notes: [TabDocumentNote], cursorCell: Int?) -> Int? {
        guard let cursorCell else { return nil }
        let frets = notes.lazy.filter { $0.cell == cursorCell }.map(\.fret)
        guard let lowest = frets.min(), let highest = frets.max() else { return nil }
        return (lowest + highest) / 2
    }

    /// Pastilles à dessiner, dédoublonnées par position : les cases d'un même
    /// morceau repassent sans cesse par les mêmes cordes et frettes, et un
    /// morceau de plusieurs milliers de notes tiendrait sinon en un pâté
    /// illisible. La case courante prime sur les autres.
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

/// Position d'une pastille sur le manche : une corde et une frette.
struct NeckPosition: Hashable, Comparable {
    let string: Int
    let fret: Int

    static func < (lhs: NeckPosition, rhs: NeckPosition) -> Bool {
        (lhs.string, lhs.fret) < (rhs.string, rhs.fret)
    }
}

/// Pastilles du morceau et pastilles de la case courante, prêtes à dessiner.
struct NeckDots: Equatable {
    var past: [NeckPosition]
    var active: [NeckPosition]
}

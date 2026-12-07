import AutogammeCore
import SwiftUI

/// Nom de corde affiché en marge, dérivé de l'accordage.
enum TabStringLabel {
    static func label(tuning: [Int], string: Int) -> String {
        guard tuning.indices.contains(string) else { return "?" }
        let name = NoteName.name(from: tuning[string])
        let pitch = String(name.prefix { !$0.isNumber && $0 != "-" })
        // Convention des tablatures ASCII : le mi aigu s'écrit en minuscule.
        return string == tuning.count - 1 && pitch == "E" ? "e" : pitch
    }
}

/// Tablature lue en défilement vertical, découpée en systèmes qui suivent la
/// largeur disponible (voir `TabLayout`).
struct TablatureView: View {
    let document: TabDocument

    var body: some View {
        GeometryReader { proxy in
            let width = max(proxy.size.width - 2 * TabLayout.pagePadding, 1)
            let cells = TabLayout.cellsPerSystem(
                forWidth: width,
                beatsPerBar: document.beatsPerBar
            )
            let systems = TabLayout.systems(lastCell: lastCell, cellsPerSystem: cells)
            ScrollView(.vertical) {
                LazyVStack(spacing: TabLayout.systemSpacing) {
                    ForEach(systems, id: \.self) { firstCell in
                        TabSystemView(
                            layout: TabLayout.systemLayout(
                                firstCell: firstCell,
                                cellsPerSystem: cells,
                                beatsPerBar: document.beatsPerBar,
                                stringCount: document.tuning.count,
                                width: width
                            ),
                            tuning: document.tuning,
                            notes: document.notes.filter {
                                $0.cell >= firstCell && $0.cell < firstCell + cells
                            }
                        )
                    }
                }
                .padding(.horizontal, TabLayout.pagePadding)
                .padding(.vertical, 12)
            }
            .background(TabSystemView.paper)
        }
    }

    private var lastCell: Int { document.notes.map(\.cell).max() ?? 0 }
}

/// Un système dessiné au Canvas : cordes, barres de mesure, marge et notes.
struct TabSystemView: View {
    let layout: TabSystemLayout
    let tuning: [Int]
    let notes: [TabDocumentNote]

    /// Fond du papier : il masque le trait derrière les chiffres.
    static let paper = Color(uiColor: .systemBackground)

    var body: some View {
        Canvas { context, _ in
            draw(in: &context)
        }
        .frame(width: layout.width, height: layout.height)
        .accessibilityElement()
        .accessibilityIdentifier("tabSystem-\(layout.firstCell)")
        .accessibilityLabel(accessibilityLabel)
    }

    private var accessibilityLabel: String {
        let occupied = Set(notes.map(\.cell)).count
        return "Système de tablature, cases \(layout.firstCell + 1) à "
            + "\(layout.firstCell + layout.cellCount), \(occupied) cases occupées"
    }

    // MARK: - Dessin

    private func draw(in context: inout GraphicsContext) {
        let rows = max(layout.stringCount, 1)
        drawStrings(&context, rows: rows)
        drawBarLines(&context, rows: rows)
        drawGutter(&context, rows: rows)
        drawNotes(&context)
    }

    private func drawStrings(_ context: inout GraphicsContext, rows: Int) {
        var path = Path()
        for row in 0..<rows {
            let y = layout.rowY(row)
            path.move(to: CGPoint(x: 0, y: y))
            path.addLine(to: CGPoint(x: layout.width, y: y))
        }
        context.stroke(path, with: .color(.secondary.opacity(0.5)), lineWidth: 1)
    }

    private func drawBarLines(_ context: inout GraphicsContext, rows: Int) {
        let cellsPerBar = max(layout.cellsPerBar, 1)
        let bars = max(1, Int((Double(layout.cellCount) / Double(cellsPerBar)).rounded(.up)))
        let top = layout.rowY(0) - layout.rowHeight * 0.55
        let bottom = layout.rowY(rows - 1) + layout.rowHeight * 0.55
        var path = Path()
        for bar in 0...bars where bar * cellsPerBar <= layout.cellCount {
            let x = layout.labelWidth + CGFloat(bar * cellsPerBar) * layout.cellWidth
            path.move(to: CGPoint(x: x, y: top))
            path.addLine(to: CGPoint(x: x, y: bottom))
        }
        context.stroke(path, with: .color(.secondary.opacity(0.7)), lineWidth: 1.5)
        for bar in 0..<bars {
            let measure = (layout.firstCell + bar * cellsPerBar) / cellsPerBar + 1
            context.draw(
                Text("\(measure)")
                    .font(.system(size: layout.glyphSize * 0.8, design: .rounded))
                    .foregroundStyle(.secondary),
                at: CGPoint(
                    x: layout.labelWidth + CGFloat(bar * cellsPerBar) * layout.cellWidth + 3 * layout.scale,
                    y: layout.topInset - layout.rowHeight
                ),
                anchor: .leading
            )
        }
    }

    private func drawGutter(_ context: inout GraphicsContext, rows: Int) {
        for row in 0..<rows {
            let string = rows - 1 - row
            drawGlyph(
                TabStringLabel.label(tuning: tuning, string: string),
                at: CGPoint(x: layout.labelWidth * 0.4, y: layout.rowY(row)),
                color: .secondary,
                in: &context
            )
        }
    }

    private func drawNotes(_ context: inout GraphicsContext) {
        for note in notes {
            drawGlyph(
                glyph(for: note),
                at: CGPoint(x: layout.cellCenter(note.cell), y: layout.y(forString: note.string)),
                color: .primary,
                in: &context
            )
        }
    }

    private func glyph(for note: TabDocumentNote) -> String {
        (note.harmonic ?? false) ? "◇\(note.fret)" : "\(note.fret)"
    }

    /// Chiffre ou libellé posé sur un trait : un fond opaque interrompt le trait.
    /// La police rétrécit si le texte dépasse la case.
    private func drawGlyph(
        _ text: String,
        at point: CGPoint,
        color: Color,
        in context: inout GraphicsContext
    ) {
        let base = min(layout.glyphSize * 1.15, layout.rowHeight * 0.9)
        let maxWidth = layout.cellWidth * 0.95
        var resolved = context.resolve(
            Text(text)
                .font(.system(size: base, weight: .medium, design: .rounded))
                .foregroundStyle(color)
        )
        let measured = resolved.measure(
            in: CGSize(width: maxWidth * 4, height: layout.rowHeight * 2)
        )
        if measured.width > maxWidth, measured.width > 0 {
            resolved = context.resolve(
                Text(text)
                    .font(.system(size: base * maxWidth / measured.width, weight: .medium, design: .rounded))
                    .foregroundStyle(color)
            )
        }
        let size = resolved.measure(in: CGSize(width: maxWidth * 4, height: layout.rowHeight * 2))
        let plate = CGRect(
            x: point.x - size.width / 2 - layout.scale,
            y: point.y - layout.rowHeight * 0.46,
            width: size.width + 2 * layout.scale,
            height: layout.rowHeight * 0.92
        )
        context.fill(Path(plate), with: .color(Self.paper))
        context.draw(resolved, at: point, anchor: .center)
    }
}

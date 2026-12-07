import AutoSheetCore
import SwiftUI

/// Position dans la grille : une case et une corde.
struct TabCursor: Equatable, Hashable {
    var cell: Int
    var string: Int
}

/// Note en cours de glissement et case survolée.
struct TabDragState: Equatable {
    var note: TabDocumentNote
    var target: TabCursor
}

/// Noms des cordes affichés en marge, dérivés de l'accordage.
enum TabGutter {
    static func label(tuning: [Int], string: Int) -> String {
        guard tuning.indices.contains(string) else { return "?" }
        let name = NoteName.name(from: tuning[string])
        let pitchClass = String(name.prefix { !$0.isNumber && $0 != "-" })
        // Convention des tablatures ASCII : le mi aigu s'écrit en minuscule.
        return string == tuning.count - 1 && pitchClass == "E" ? "e" : pitchClass
    }
}

extension TabSystemLayout {
    /// Fond du papier : sert aussi à masquer le trait derrière les chiffres.
    static let paper = Color(nsColor: .textBackgroundColor)
}

/// Système de tablature dessiné au Canvas, avec ses zones cliquables.
struct TabSystemView: View {
    let layout: TabSystemLayout
    let tuning: [Int]
    let notes: [TabDocumentNote]
    let cursor: TabCursor?
    let drag: TabDragState?
    let onSelect: (TabCursor) -> Void
    let onDragChanged: (TabDocumentNote, TabCursor) -> Void
    let onDragEnded: (TabDocumentNote, TabCursor) -> Void
    let onDelete: (TabDocumentNote) -> Void
    let onToggleHarmonic: (TabDocumentNote) -> Void
    let onAddNote: (Int, Int) -> Void

    private var coordinateSpaceName: String { "tab-system-\(layout.firstCell)" }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Canvas { context, _ in draw(&context) }
                .frame(width: layout.width, height: layout.height)
            Color.clear
                .frame(width: layout.width, height: layout.height)
                .contentShape(Rectangle())
                .onTapGesture { point in onSelect(target(at: point)) }
            ForEach(notes) { note in
                hitArea(note)
            }
        }
        .frame(width: layout.width, height: layout.height, alignment: .topLeading)
        .coordinateSpace(name: coordinateSpaceName)
    }

    // MARK: - Dessin

    private func draw(_ context: inout GraphicsContext) {
        let rows = max(layout.stringCount, 1)
        drawSelection(&context, rows: rows)
        var lines = Path()
        for row in 0..<rows {
            let y = layout.rowY(row)
            lines.move(to: CGPoint(x: 0, y: y))
            lines.addLine(to: CGPoint(x: layout.width, y: y))
        }
        context.stroke(lines, with: .color(.secondary.opacity(0.5)), lineWidth: 1)
        drawBarlines(&context, rows: rows)
        drawGutter(&context, rows: rows)
        drawNotes(&context)
        drawDropPreview(&context)
    }

    private func drawSelection(_ context: inout GraphicsContext, rows: Int) {
        guard let cursor, cursor.cell >= layout.firstCell,
              cursor.cell < layout.firstCell + layout.cellCount else { return }
        let rect = CGRect(
            x: layout.cellStart(cursor.cell),
            y: layout.rowY(0) - layout.rowHeight / 2,
            width: layout.cellWidth,
            height: CGFloat(rows - 1) * layout.rowHeight + layout.rowHeight
        )
        let path = Path(roundedRect: rect, cornerRadius: 3 * layout.scale)
        context.fill(path, with: .color(Color.accentColor.opacity(0.14)))
        context.stroke(path, with: .color(Color.accentColor.opacity(0.55)), lineWidth: 1)
    }

    private func drawBarlines(_ context: inout GraphicsContext, rows: Int) {
        let cellsPerBar = max(layout.cellsPerBar, 1)
        let bars = max(1, layout.cellCount / cellsPerBar)
        let top = layout.rowY(0) - layout.rowHeight * 0.55
        let bottom = layout.rowY(rows - 1) + layout.rowHeight * 0.55
        var path = Path()
        for bar in 0...bars where bar * cellsPerBar <= layout.cellCount {
            let x = layout.labelWidth + CGFloat(bar * cellsPerBar) * layout.cellWidth
            path.move(to: CGPoint(x: x, y: top))
            path.addLine(to: CGPoint(x: x, y: bottom))
        }
        context.stroke(path, with: .color(.secondary.opacity(0.75)), lineWidth: 1.5)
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
                TabGutter.label(tuning: tuning, string: string),
                at: CGPoint(x: layout.labelWidth * 0.4, y: layout.rowY(row)),
                color: .secondary,
                in: &context
            )
        }
    }

    private func drawNotes(_ context: inout GraphicsContext) {
        for note in notes {
            let selected = cursor == TabCursor(cell: note.cell, string: note.string)
            if selected {
                let rect = layout.noteRect(cell: note.cell, string: note.string).insetBy(dx: 1, dy: 1)
                context.fill(
                    Path(roundedRect: rect, cornerRadius: 3 * layout.scale),
                    with: .color(Color.accentColor.opacity(0.3))
                )
            }
            drawGlyph(
                glyph(for: note),
                at: CGPoint(x: layout.cellCenter(note.cell), y: layout.y(forString: note.string)),
                color: selected ? .accentColor : .primary,
                in: &context
            )
        }
    }

    private func drawDropPreview(_ context: inout GraphicsContext) {
        guard let drag, drag.target.cell >= layout.firstCell,
              drag.target.cell < layout.firstCell + layout.cellCount else { return }
        let rect = layout.noteRect(cell: drag.target.cell, string: drag.target.string).insetBy(dx: 1, dy: 1)
        let path = Path(roundedRect: rect, cornerRadius: 3 * layout.scale)
        context.fill(path, with: .color(Color.accentColor.opacity(0.18)))
        context.stroke(path, with: .color(Color.accentColor.opacity(0.85)), style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
        context.draw(
            Text(glyph(for: drag.note))
                .font(.system(size: layout.glyphSize, weight: .semibold, design: .rounded))
                .foregroundStyle(Color.accentColor),
            at: CGPoint(x: layout.cellCenter(drag.target.cell), y: layout.y(forString: drag.target.string)),
            anchor: .center
        )
    }

    private func glyph(for note: TabDocumentNote) -> String {
        (note.harmonic ?? false) ? "◇\(note.fret)" : "\(note.fret)"
    }

    /// Chiffre ou libellé posé sur un trait : un fond opaque interrompt le trait.
    private func drawGlyph(
        _ text: String,
        at point: CGPoint,
        color: Color,
        in context: inout GraphicsContext
    ) {
        let width = max(CGFloat(text.count) * layout.glyphSize * 0.66, layout.glyphSize)
        let height = min(layout.rowHeight * 0.92, layout.glyphSize * 1.6)
        context.fill(
            Path(CGRect(x: point.x - width / 2, y: point.y - height / 2, width: width, height: height)),
            with: .color(TabSystemLayout.paper)
        )
        context.draw(
            Text(text)
                .font(.system(size: layout.glyphSize, weight: .medium, design: .rounded))
                .foregroundStyle(color),
            at: point,
            anchor: .center
        )
    }

    // MARK: - Interactions

    private func target(at point: CGPoint) -> TabCursor {
        TabCursor(cell: layout.cell(atX: point.x), string: layout.string(atY: point.y))
    }

    @ViewBuilder
    private func hitArea(_ note: TabDocumentNote) -> some View {
        let rect = layout.noteRect(cell: note.cell, string: note.string)
        Color.clear
            .frame(width: rect.width, height: rect.height)
            .contentShape(Rectangle())
            .offset(x: rect.minX, y: rect.minY)
            .onTapGesture { onSelect(TabCursor(cell: note.cell, string: note.string)) }
            .gesture(
                DragGesture(minimumDistance: 3, coordinateSpace: .named(coordinateSpaceName))
                    .onChanged { value in onDragChanged(note, target(at: value.location)) }
                    .onEnded { value in onDragEnded(note, target(at: value.location)) }
            )
            .contextMenu { menu(for: note) }
            .help("Case \(note.cell + 1), corde \(TabGutter.label(tuning: tuning, string: note.string)), frette \(note.fret)")
    }

    @ViewBuilder
    private func menu(for note: TabDocumentNote) -> some View {
        Button("Supprimer", role: .destructive) { onDelete(note) }
        Toggle("Harmonique", isOn: Binding(
            get: { note.harmonic ?? false },
            set: { _ in onToggleHarmonic(note) }
        ))
        let free = freeStrings(atCell: note.cell)
        if !free.isEmpty {
            Menu("Ajouter une note à cette case") {
                ForEach(free, id: \.self) { string in
                    Button("Corde \(TabGutter.label(tuning: tuning, string: string))") {
                        onAddNote(note.cell, string)
                    }
                }
            }
        }
    }

    /// Cordes libres d'une case, de la plus aiguë à la plus grave.
    private func freeStrings(atCell cell: Int) -> [Int] {
        let used = Set(notes.filter { $0.cell == cell }.map(\.string))
        let available = (0..<max(layout.stringCount, 1)).filter { !used.contains($0) }
        return Array(available.reversed())
    }
}

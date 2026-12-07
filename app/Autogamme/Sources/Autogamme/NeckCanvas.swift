import AutogammeCore
import SwiftUI

/// Dessin du manche seul : cordes horizontales, frettes verticales, repères,
/// libellés d'accordage au sillet et pastilles de notes. Le défilement et le
/// choix des notes sont laissés à `NeckView`.
struct NeckCanvas: View {
    let layout: NeckLayout
    /// Hauteurs MIDI des cordes, de la plus grave à la plus aiguë.
    let tuning: [Int]
    let notes: [TabDocumentNote]
    let cursorCell: Int?

    var body: some View {
        Canvas { context, _ in draw(&context) }
            .frame(width: layout.width, height: layout.height)
            .accessibilityLabel(descriptiveLabel)
    }

    private var dots: NeckDots {
        NeckWindow.dots(notes, cursorCell: cursorCell)
    }

    private var descriptiveLabel: String {
        "Manche, \(layout.fretCount) frettes, \(dots.past.count + dots.active.count) positions occupées"
    }

    private func draw(_ context: inout GraphicsContext) {
        drawFretboard(&context)
        drawStrings(&context)
        drawFretLines(&context)
        drawTuningLabels(&context)
        drawNotes(&context)
    }

    private func drawFretboard(_ context: inout GraphicsContext) {
        let top = layout.stringY(layout.stringCount - 1) - layout.rowGap * 0.6
        let bottom = layout.stringY(0) + layout.rowGap * 0.6
        let rect = CGRect(
            x: layout.nutX,
            y: top,
            width: layout.width - layout.nutX,
            height: bottom - top
        )
        context.fill(Path(roundedRect: rect, cornerRadius: 4), with: .color(.white.opacity(0.05)))
        var markers = Path()
        let radius = min(layout.rowGap * 0.16, 3.4)
        for fret in 1...layout.fretCount where layout.hasMarker(at: fret) {
            for y in layout.markerY(at: fret) {
                markers.addEllipse(in: CGRect(
                    x: layout.fretCellCenter(fret) - radius,
                    y: y - radius,
                    width: radius * 2,
                    height: radius * 2
                ))
            }
        }
        context.fill(markers, with: .color(.secondary.opacity(0.45)))
    }

    private func drawStrings(_ context: inout GraphicsContext) {
        for string in 0..<layout.stringCount {
            var path = Path()
            path.move(to: CGPoint(x: layout.nutX, y: layout.stringY(string)))
            path.addLine(to: CGPoint(x: layout.width, y: layout.stringY(string)))
            context.stroke(
                path,
                with: .color(.secondary.opacity(0.8)),
                lineWidth: layout.lineWidth(forString: string)
            )
        }
    }

    private func drawFretLines(_ context: inout GraphicsContext) {
        let top = layout.stringY(layout.stringCount - 1) - layout.rowGap * 0.25
        let bottom = layout.stringY(0) + layout.rowGap * 0.25
        var frets = Path()
        for fret in 1...layout.fretCount {
            frets.move(to: CGPoint(x: layout.fretLineX(fret), y: top))
            frets.addLine(to: CGPoint(x: layout.fretLineX(fret), y: bottom))
        }
        context.stroke(frets, with: .color(.secondary.opacity(0.4)), lineWidth: 1)
        // Le sillet se distingue des frettes par son épaisseur.
        var nut = Path()
        nut.move(to: CGPoint(x: layout.nutX, y: top))
        nut.addLine(to: CGPoint(x: layout.nutX, y: bottom))
        context.stroke(nut, with: .color(.secondary.opacity(0.9)), lineWidth: 3.5)
    }

    private func drawTuningLabels(_ context: inout GraphicsContext) {
        for string in 0..<layout.stringCount {
            context.draw(
                Text(TabGutter.label(tuning: tuning, string: string))
                    .font(.system(size: layout.glyphSize * 0.8, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary),
                at: CGPoint(x: layout.labelX, y: layout.stringY(string)),
                anchor: .center
            )
        }
    }

    private func drawNotes(_ context: inout GraphicsContext) {
        let dots = dots
        for position in dots.past {
            drawDot(position, active: false, in: &context)
        }
        // La case courante par-dessus, pour qu'aucune pastille du morceau ne la
        // recouvre.
        for position in dots.active {
            drawDot(position, active: true, in: &context)
        }
    }

    private func drawDot(_ position: NeckPosition, active: Bool, in context: inout GraphicsContext) {
        let point = layout.notePoint(fret: position.fret, string: position.string)
        let diameter = active ? layout.noteDiameter + 3 : layout.noteDiameter
        let rect = CGRect(
            x: point.x - diameter / 2,
            y: point.y - diameter / 2,
            width: diameter,
            height: diameter
        )
        if active {
            context.fill(
                Path(ellipseIn: rect.insetBy(dx: -2.5, dy: -2.5)),
                with: .color(Color.accentColor.opacity(0.22))
            )
            context.fill(Path(ellipseIn: rect), with: .color(Color.accentColor))
            context.stroke(
                Path(ellipseIn: rect), with: .color(.white.opacity(0.85)), lineWidth: 1
            )
        } else {
            context.fill(Path(ellipseIn: rect), with: .color(Color.accentColor.opacity(0.26)))
        }
        context.draw(
            Text("\(position.fret)")
                .font(.system(
                    size: glyphSize(forFret: position.fret, active: active),
                    weight: active ? .semibold : .medium,
                    design: .rounded
                ))
                .foregroundStyle(active ? Color.white : Color.primary.opacity(0.9)),
            at: point,
            anchor: .center
        )
    }

    /// Les frettes à deux chiffres doivent tenir dans la pastille.
    private func glyphSize(forFret fret: Int, active: Bool) -> CGFloat {
        let base = layout.glyphSize * (active ? 1.1 : 1)
        return fret >= 10 ? base * 0.82 : base
    }
}

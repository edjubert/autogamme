import AutoSheetCore
import SwiftUI

/// Manche de guitare classique : le dessin de `NeckCanvas`, le choix des notes
/// affichées et le défilement horizontal. Le surlignage suit `cursorCell` sans
/// recharger le document.
struct NeckView: View {
    let document: TabDocument
    /// Hauteurs MIDI des cordes, de la plus grave à la plus aiguë.
    let tuning: [Int]
    let cursorCell: Int?

    @State private var mode: NeckDisplayMode = .wholeSong
    /// Décalage choisi à la main en faisant glisser le manche. `nil` laisse la
    /// vue suivre la case courante.
    @State private var manualOffset: CGFloat?
    /// Décalage au début d'un glissement, pour ne pas cumuler les translations.
    @State private var dragOrigin: CGFloat?

    private var fretCount: Int {
        NeckLayout.fretCount(forMaximumFret: document.notes.map(\.fret).max() ?? 0)
    }

    private var visibleNotes: [TabDocumentNote] {
        NeckWindow.notes(document.notes, mode: mode, cursorCell: cursorCell)
    }

    /// Frette à ramener dans la vue pendant la lecture.
    private var focusFret: Int? {
        NeckWindow.focusFret(document.notes, cursorCell: cursorCell)
    }

    var body: some View {
        VStack(spacing: 6) {
            controls
            GeometryReader { proxy in
                let layout = NeckLayout(
                    stringCount: tuning.count,
                    fretCount: fretCount,
                    available: proxy.size
                )
                neck(layout, viewportWidth: proxy.size.width)
                    .frame(height: layout.height)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(.top, 8)
    }

    private var controls: some View {
        HStack(spacing: 12) {
            Picker("Notes affichées", selection: $mode) {
                ForEach(NeckDisplayMode.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 300)
            .accessibilityLabel("Notes affichées sur le manche")
            if let cursorCell {
                Text("Case \(cursorCell + 1)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Case en cours de lecture : \(cursorCell + 1)")
            }
            Spacer()
        }
        .padding(.horizontal, 24)
    }

    private func neck(_ layout: NeckLayout, viewportWidth: CGFloat) -> some View {
        let offset = horizontalOffset(layout, viewportWidth: viewportWidth)
        return NeckCanvas(
            layout: layout,
            tuning: tuning,
            notes: visibleNotes,
            cursorCell: cursorCell
        )
        .offset(x: -offset)
        .frame(width: viewportWidth, height: layout.height, alignment: .leading)
        .clipped()
        .contentShape(Rectangle())
        .gesture(pan(layout, viewportWidth: viewportWidth, currentOffset: offset))
        .onChange(of: focusFret) { _, _ in
            // La lecture reprend la main sur un déplacement manuel.
            withAnimation(.easeInOut(duration: 0.25)) { manualOffset = nil }
        }
    }

    /// Décalage affiché : celui du geste en cours, sinon celui qui amène la case
    /// courante dans la vue.
    private func horizontalOffset(_ layout: NeckLayout, viewportWidth: CGFloat) -> CGFloat {
        if let manualOffset {
            return min(max(manualOffset, 0), max(0, layout.width - viewportWidth))
        }
        let fret = layout.clampedFret(focusFret ?? 1)
        return layout.offset(centeringFret: fret, viewportWidth: viewportWidth)
    }

    /// Glissement horizontal du manche, quand le morceau dépasse la vue.
    private func pan(
        _ layout: NeckLayout, viewportWidth: CGFloat, currentOffset: CGFloat
    ) -> some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { value in
                let origin = dragOrigin ?? currentOffset
                dragOrigin = origin
                manualOffset = min(
                    max(origin - value.translation.width, 0),
                    max(0, layout.width - viewportWidth)
                )
            }
            .onEnded { _ in dragOrigin = nil }
    }
}

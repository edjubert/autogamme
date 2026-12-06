import SwiftUI

struct DetailView: View {
    @EnvironmentObject var store: Store
    let generation: Generation

    enum DisplayMode: String, CaseIterable, Identifiable {
        case sheet = "Partition"
        case tab = "Tablature"
        case both = "Les deux"
        case neck = "Manche"
        var id: String { rawValue }
    }

    @State private var mode: DisplayMode = .both
    @StateObject private var player = Player()

    private var files: ManifestFiles { generation.manifest.files }

    var body: some View {
        VStack(spacing: 0) {
            header
            Picker("Affichage", selection: $mode) {
                ForEach(DisplayMode.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 32)
            .padding(.vertical, 8)

            Divider()

            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()

            playerBar
                .padding(.horizontal, 32)
                .padding(.vertical, 8)
        }
        .navigationTitle(generation.manifest.title)
        .onAppear {
            player.load(url: store.file(generation, files.audio))
        }
    }

    private var header: some View {
        HStack {
            Button {
                store.detailGeneration = nil
            } label: {
                Label("Retour", systemImage: "chevron.left")
            }
            .buttonStyle(.plain)
            VStack(alignment: .leading, spacing: 2) {
                Text(generation.manifest.title)
                    .font(.headline)
                    .lineLimit(1)
                Text(generation.manifest.source)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            Picker("Accordage", selection: Binding(
                get: { generation.tuningId },
                set: { store.setTuning($0, for: generation.id) }
            )) {
                ForEach(store.tunings) { tuning in
                    Text(tuning.name).tag(tuning.id)
                }
            }
            .frame(width: 200)
            Button {
                store.pendingTuningId = generation.tuningId
                store.detailGeneration = nil
                store.selectedSidebar = .tuner
            } label: {
                Label("Accorder la guitare", systemImage: "tuningfork")
            }
            Button {
                store.toggleFavorite(generation.id)
            } label: {
                Image(systemName: generation.favorite ? "star.fill" : "star")
                    .foregroundStyle(generation.favorite ? .yellow : .primary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 32)
        .padding(.vertical, 8)
    }

    @ViewBuilder
    private var content: some View {
        let cursorCell = Int(player.currentTime * 1000 / max(generation.manifest.cellMs, 1))
        switch mode {
        case .sheet:
            if let svg = files.svg {
                ScoreWebView(url: store.file(generation, svg))
            } else {
                placeholder("Pas de rendu SVG (installe l'extra 'render' du moteur).")
            }
        case .tab:
            if let pdfName = files.tabPdf, FileManager.default.fileExists(atPath: store.file(generation, pdfName).path) {
                TabPDFView(url: store.file(generation, pdfName))
            } else {
                tabView(cursorCell: cursorCell)
            }
        case .both:
            HSplitView {
                if let svg = files.svg {
                    ScoreWebView(url: store.file(generation, svg))
                } else {
                    placeholder("Pas de rendu SVG.")
                }
                if let pdfName = files.tabPdf, FileManager.default.fileExists(atPath: store.file(generation, pdfName).path) {
                    TabPDFView(url: store.file(generation, pdfName))
                } else {
                    tabView(cursorCell: cursorCell)
                }
            }
        case .neck:
            placeholder("Le manche de guitare arrive plus tard.")
        }
    }

    private func tabView(cursorCell: Int) -> some View {
        Group {
            if let text = try? String(contentsOf: store.file(generation, files.tab), encoding: .utf8) {
                TabScoreView(text: text, cellMs: generation.manifest.cellMs, cursorCell: cursorCell)
            } else {
                placeholder("Tablature illisible.")
            }
        }
    }

    private func placeholder(_ message: String) -> some View {
        Text(message)
            .foregroundStyle(.secondary)
    }

    private var playerBar: some View {
        HStack(spacing: 12) {
            Button {
                player.toggle()
            } label: {
                Image(systemName: player.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                    .font(.title2)
            }
            .buttonStyle(.plain)
            .disabled(player.duration == 0)
            Slider(
                value: Binding(
                    get: { player.currentTime },
                    set: { player.seek(to: $0) }
                ),
                in: 0...max(player.duration, 0.001)
            )
            Text("\(format(player.currentTime)) / \(format(player.duration))")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 110, alignment: .trailing)
        }
    }

    private func format(_ seconds: Double) -> String {
        let minutes = Int(seconds) / 60
        let secs = Int(seconds) % 60
        return String(format: "%d:%02d", minutes, secs)
    }
}

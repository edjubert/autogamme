import AutoSheetCore
import PDFKit
import SwiftUI

struct DetailView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var guitarProExporter: GuitarProExporter
    let generation: Generation

    enum DisplayMode: String, CaseIterable, Identifiable {
        case sheet = "Partition"
        case tab = "Tablature"
        case both = "Les deux"
        case neck = "Manche"
        var id: String { rawValue }
    }

    private struct DisplayAssets {
        let generationID: UUID
        let svg: URL?
        let pdf: PDFDocument?
        let tablature: Tablature?
        /// Document de tablature éditable (tablature.json), source du manche.
        let document: TabDocument?
    }

    @State private var mode: DisplayMode = .both
    @State private var assets: DisplayAssets?
    @State private var isEditingTab = false
    @State private var isSharing = false
    @StateObject private var player = Player()

    /// Clé de rechargement : change quand l'accordage ou les sorties changent.
    private var reloadKey: String {
        let files = generation.manifest.files
        return [
            generation.id.uuidString,
            generation.tuningId,
            String(generation.manifest.cellMs),
            String(generation.manifest.noteCount),
            files.svg ?? "",
            files.tabPdf ?? "",
            files.playback ?? "",
            files.tabJson ?? "",
        ].joined(separator: "|")
    }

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
        .task(id: reloadKey) {
            store.refreshManifest(id: generation.id)
            loadAssets()
        }
        .sheet(isPresented: $isEditingTab) {
            TabEditorView(generation: generation)
                .environmentObject(store)
        }
        .onDisappear {
            player.unload()
            assets = nil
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
            Button {
                isEditingTab = true
            } label: {
                Label("Éditer", systemImage: "pencil.line")
            }
            .disabled(generation.manifest.files.tabJson == nil || store.isRerendering)
            .help("Éditer la tablature")
            Button {
                isSharing = true
            } label: {
                Label("Partager vers iPhone", systemImage: "qrcode")
            }
            .help("Envoyer la génération à l’app iPhone sur le même réseau")
            .sheet(isPresented: $isSharing) {
                ShareView(
                    generation: generation,
                    directory: store.directory(generation),
                    enginePath: store.engineExecutablePath
                )
            }
            Button {
                guitarProExporter.export(
                    title: generation.manifest.title,
                    generationDirectory: store.directory(generation),
                    enginePath: store.engineExecutablePath
                )
            } label: {
                Label("Exporter en Guitar Pro…", systemImage: "square.and.arrow.down")
            }
            .disabled(guitarProExporter.isExporting)
            .help("Écrire un fichier .gp5 pour Guitar Pro, MuseScore ou TuxGuitar")
            Menu {
                Button("Recalculer la tablature et la partition") {
                    Task { await store.rerenderGeneration(id: generation.id) }
                }
                Button("Relancer la transcription (audio conservé)") {
                    Task { await store.regenerateGeneration(id: generation.id) }
                }
            } label: {
                Label("Regénérer", systemImage: "arrow.clockwise")
            }
            .disabled(store.isRerendering)
            Picker("Accordage", selection: Binding(
                get: { store.tuning(id: generation.tuningId).id },
                set: { newId in
                    store.setTuning(newId, for: generation.id)
                    Task { await store.rerenderGeneration(id: generation.id) }
                }
            )) {
                ForEach(store.tunings) { tuning in
                    Text(tuning.name).tag(tuning.id)
                }
            }
            .frame(width: 200)
            if store.isRerendering {
                ProgressView()
                    .controlSize(.small)
                    .help("Recalcul de la partition et de la tablature…")
            }
            if guitarProExporter.isExporting {
                ProgressView()
                    .controlSize(.small)
                    .help("Export Guitar Pro en cours…")
            }
            Button {
                store.pendingTuningId = generation.tuningId
                store.selectSidebar(.tuner)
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
            .accessibilityLabel(generation.favorite ? "Retirer des favoris" : "Ajouter aux favoris")
        }
        .padding(.horizontal, 32)
        .padding(.vertical, 8)
    }

    @ViewBuilder
    private var content: some View {
        if let assets, assets.generationID == generation.id {
            switch mode {
            case .sheet:
                sheetView(assets)
            case .tab:
                tabView(assets)
            case .both:
                HSplitView {
                    sheetView(assets)
                    tabView(assets)
                }
            case .neck:
                neckView(assets)
            }
        } else {
            ProgressView()
        }
    }

    @ViewBuilder
    private func sheetView(_ assets: DisplayAssets) -> some View {
        if let svg = assets.svg {
            ScoreWebView(url: svg).id(svg)
        } else {
            placeholder("Le rendu SVG de la partition est indisponible.")
        }
    }

    @ViewBuilder
    private func tabView(_ assets: DisplayAssets) -> some View {
        let cell = cursorCell(in: assets.tablature)
        if let pdf = assets.pdf {
            TabPDFView(document: pdf, cursorCell: cell)
        } else if let tablature = assets.tablature {
            TabScoreView(tablature: tablature, cursorCell: cell)
        } else {
            placeholder("Aucune tablature lisible.")
        }
    }

    private func cursorCell(in tablature: Tablature?) -> Int? {
        guard let cell = playbackCell else { return nil }
        if let tablature, cell >= tablature.cellCount { return nil }
        return cell
    }

    /// Case de tablature correspondant à la position du lecteur, sans borne :
    /// le manche n'a pas de longueur écrite à respecter.
    private var playbackCell: Int? {
        let cellMs = generation.manifest.cellMs
        guard player.duration > 0, generation.manifest.noteCount > 0, cellMs > 0,
              let cell = TabGrid.cell(
                for: player.currentTime,
                beats: generation.manifest.beats,
                cellMs: cellMs
              ),
              cell >= 0 else { return nil }
        return cell
    }

    @ViewBuilder
    private func neckView(_ assets: DisplayAssets) -> some View {
        if let document = assets.document {
            NeckView(
                document: document,
                tuning: tuning(for: document),
                cursorCell: playbackCell
            )
        } else {
            placeholder("Tablature.json absent : le manche n’a pas de notes à afficher.")
        }
    }

    /// Accordage du manche : celui du document, qui indexe les frettes, sinon
    /// celui du manifeste, sinon celui de la génération.
    private func tuning(for document: TabDocument) -> [Int] {
        if document.tuning.count >= 2 { return document.tuning }
        if let tuning = generation.manifest.tuning, tuning.count >= 2 { return tuning }
        return store.tuning(id: generation.tuningId).stringPitches
    }

    private func loadAssets() {
        guard !Task.isCancelled else { return }
        let files = generation.manifest.files
        var pdf: PDFDocument?
        if let url = existingFile(files.tabPdf), let document = PDFDocument(url: url),
           !document.isLocked, document.pageCount > 0 {
            pdf = document
        }
        var tablature: Tablature?
        if let url = existingFile(files.tab), let text = try? String(contentsOf: url, encoding: .utf8),
           !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            tablature = Tablature(text: text)
        }
        assets = DisplayAssets(
            generationID: generation.id,
            svg: existingFile(files.svg),
            pdf: pdf,
            tablature: tablature,
            document: store.tabDocument(for: generation)
        )
        player.load(
            audioURL: existingFile(files.audio),
            midiURL: existingFile(files.playback) ?? existingFile(files.midi)
        )
    }

    private func existingFile(_ name: String?) -> URL? {
        guard let name else { return nil }
        let url = store.file(generation, name)
        guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { return nil }
        return url
    }

    private func placeholder(_ message: String) -> some View {
        Text(message)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var playerBar: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 12) {
                Button {
                    player.toggle()
                } label: {
                    Image(systemName: player.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                        .font(.title2)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(player.isPlaying ? "Mettre en pause" : "Lancer la lecture")
                .disabled(player.duration == 0)
                Slider(
                    value: Binding(
                        get: { player.currentTime },
                        set: { player.seek(to: $0) }
                    ),
                    in: 0...max(player.duration, 0.001)
                )
                .accessibilityLabel("Position de lecture")
                .disabled(player.duration == 0)
                Text("\(format(player.currentTime)) / \(format(player.duration))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 110, alignment: .trailing)
                if player.midiAvailable {
                    Picker("Son", selection: Binding(
                        get: { player.source },
                        set: { player.setSource($0) }
                    )) {
                        ForEach(PlaybackSource.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 220)
                    .accessibilityLabel("Source sonore de la lecture")
                }
            }
            if let error = player.errorMessage {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let error = store.tuningError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
    }

    private func format(_ seconds: Double) -> String {
        let elapsed = Int(exactly: seconds.rounded(.down)) ?? 0
        return "\(elapsed / 60):\(String(format: "%02d", elapsed % 60))"
    }
}

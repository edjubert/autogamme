import SwiftUI

/// Écran 1 : morceaux importés, avec titre, date et ouverture.
struct LibraryView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var imports: ImportService
    @EnvironmentObject private var bundleImports: BundleImportService

    var body: some View {
        NavigationStack {
            List {
                if imports.phase != .idle {
                    Section {
                        banner
                    }
                }
                if bundleImports.phase != .idle {
                    Section {
                        archiveBanner
                    }
                }
                if library.scores.isEmpty {
                    Section {
                        ContentUnavailableView(
                            "Aucun morceau",
                            systemImage: "music.note.list",
                            description: Text("Scanne le QR code affiché par l'app macOS dans l'onglet Importer.")
                        )
                    }
                } else {
                    Section("Morceaux") {
                        ForEach(library.scores) { score in
                            NavigationLink(value: score) {
                                row(for: score)
                            }
                        }
                    }
                }
                if let error = library.errorMessage {
                    Section {
                        Text(error)
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }
            }
            .navigationTitle("Bibliothèque")
            .navigationDestination(for: ImportedScore.self) { score in
                ScoreDetailView(score: score)
            }
            .refreshable {
                library.reload()
            }
            .toolbar {
                Button("Actualiser", systemImage: "arrow.clockwise") {
                    library.reload()
                }
            }
            .onAppear {
                library.reload()
            }
        }
    }

    private func row(for score: ImportedScore) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(score.displayTitle)
                .font(.headline)
                .lineLimit(2)
            HStack(spacing: 8) {
                if let date = score.createdAt {
                    Text(date.formatted(date: .abbreviated, time: .shortened))
                } else {
                    Text("Date inconnue")
                }
                if let bpm = score.manifest.bpm, bpm > 0 {
                    Text(String(format: "%.0f bpm", bpm))
                }
                Text("\(score.manifest.noteCount) notes")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private var banner: some View {
        switch imports.phase {
        case .idle:
            EmptyView()
        case .downloading(let message, let progress):
            VStack(alignment: .leading, spacing: 6) {
                Text(message)
                    .font(.callout)
                ProgressView(value: min(max(progress, 0), 1))
            }
        case .finished(let title):
            Label("« \(title) » importé", systemImage: "checkmark.circle")
                .foregroundStyle(.green)
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle")
                .foregroundStyle(.orange)
        }
    }

    @ViewBuilder
    private var archiveBanner: some View {
        switch bundleImports.phase {
        case .idle:
            EmptyView()
        case .importing(let name):
            VStack(alignment: .leading, spacing: 6) {
                Text("Import de « \(name) »…")
                    .font(.callout)
                ProgressView()
            }
        case .finished(let title):
            Label("« \(title) » importé depuis l'archive", systemImage: "checkmark.circle")
                .foregroundStyle(.green)
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle")
                .foregroundStyle(.orange)
        }
    }
}

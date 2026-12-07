import AutoSheetCore
import SwiftUI

struct HistoryView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var guitarPro: GuitarProOpener
    let favoritesOnly: Bool

    private var items: [Generation] {
        store.generations
            .filter { favoritesOnly ? $0.favorite : true }
            .sorted { $0.createdAt > $1.createdAt }
    }

    var body: some View {
        Group {
            if items.isEmpty {
                Text(favoritesOnly ? "Aucun favori." : "Aucune génération pour l'instant.")
                    .foregroundStyle(.secondary)
            } else {
                List(items) { generation in
                    Button {
                        store.detailGeneration = generation
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(generation.manifest.title)
                                    .lineLimit(1)
                                Text(generation.createdAt.formatted(date: .abbreviated, time: .shortened))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(store.tuning(id: generation.tuningId).name)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            if generation.favorite {
                                Image(systemName: "star.fill")
                                    .foregroundStyle(.yellow)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .navigationTitle(favoritesOnly ? "Favoris" : "Historique")
        .toolbar {
            Button {
                guitarPro.isImporting = true
            } label: {
                Label("Ouvrir un fichier Guitar Pro…", systemImage: "guitars")
            }
            .help("Afficher une tablature Guitar Pro (gp3, gp4, gp5, gpx, gp7) en lecture seule")
        }
    }
}

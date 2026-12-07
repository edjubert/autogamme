import SwiftUI

enum SidebarItem: String, CaseIterable, Identifiable, Hashable {
    case search = "Recherche"
    case history = "Historique"
    case favorites = "Favoris"
    case tuner = "Accordeur"
    case settings = "Réglages"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .search: "magnifyingglass"
        case .history: "clock.arrow.circlepath"
        case .favorites: "star"
        case .tuner: "tuningfork"
        case .settings: "gearshape"
        }
    }
}

struct ContentView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var guitarPro: GuitarProOpener
    @EnvironmentObject var guitarProExporter: GuitarProExporter

    var body: some View {
        NavigationSplitView {
            List(selection: Binding<SidebarItem?>(
                get: { store.selectedSidebar },
                set: { if let item = $0 { store.selectSidebar(item) } }
            )) {
                ForEach(SidebarItem.allCases) { item in
                    Button {
                        store.selectSidebar(item)
                    } label: {
                        Label(item.rawValue, systemImage: item.icon)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                    .tag(item)
                }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
            .background(Color.black.opacity(0.25))
            .navigationSplitViewColumnWidth(min: 180, ideal: 200, max: 240)
        } detail: {
            if let generation = store.detailGeneration {
                DetailView(generation: generation)
                    .id(generation.id)
            } else {
                switch store.selectedSidebar {
                case .search: SearchView()
                case .history: HistoryView(favoritesOnly: false)
                case .favorites: HistoryView(favoritesOnly: true)
                case .tuner: TunerView()
                case .settings: SettingsView()
                }
            }
        }
        .alert("Données locales", isPresented: Binding(
            get: { store.storageError != nil },
            set: { if !$0 { store.storageError = nil } }
        )) {
            Button("OK", role: .cancel) { store.storageError = nil }
        } message: {
            Text(store.storageError ?? "")
        }
        .fileImporter(
            isPresented: $guitarPro.isImporting,
            allowedContentTypes: GuitarProFormat.importables
        ) { resultat in
            switch resultat {
            case .success(let url): guitarPro.open(url)
            case .failure(let erreur): guitarPro.error = erreur.localizedDescription
            }
        }
        .sheet(item: $guitarPro.file) { file in
            GuitarProViewerSheet(file: file)
        }
        .alert("Ouverture impossible", isPresented: Binding(
            get: { guitarPro.error != nil },
            set: { if !$0 { guitarPro.error = nil } }
        )) {
            Button("OK", role: .cancel) { guitarPro.error = nil }
        } message: {
            Text(guitarPro.error ?? "")
        }
        .alert("Export Guitar Pro impossible", isPresented: Binding(
            get: { guitarProExporter.errorMessage != nil },
            set: { if !$0 { guitarProExporter.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { guitarProExporter.errorMessage = nil }
        } message: {
            Text(guitarProExporter.errorMessage ?? "")
        }
        .preferredColorScheme(.dark)
    }
}

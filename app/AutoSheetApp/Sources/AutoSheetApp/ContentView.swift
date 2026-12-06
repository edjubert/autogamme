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
    @State private var columnVisibility: NavigationSplitViewVisibility = .all

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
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
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button {
                    withAnimation {
                        columnVisibility = columnVisibility == .all ? .detailOnly : .all
                    }
                } label: {
                    Image(systemName: "sidebar.left")
                }
                .help("Afficher/masquer la barre latérale")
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
        .preferredColorScheme(.dark)
    }
}

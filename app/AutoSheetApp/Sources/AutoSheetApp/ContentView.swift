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

    var body: some View {
        NavigationSplitView {
            List(selection: $store.selectedSidebar) {
                ForEach(SidebarItem.allCases) { item in
                    Label(item.rawValue, systemImage: item.icon).tag(item)
                }
            }
            .listStyle(.sidebar)
            .frame(minWidth: 200)
        } detail: {
            if let generation = store.detailGeneration {
                DetailView(generation: generation)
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
    }
}

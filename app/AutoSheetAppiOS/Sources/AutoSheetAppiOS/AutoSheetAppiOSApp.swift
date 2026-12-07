import SwiftUI

@main
struct AutoSheetAppiOSApp: App {
    @StateObject private var library = LibraryStore()
    @StateObject private var imports = ImportService()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(library)
                .environmentObject(imports)
        }
    }
}

struct RootView: View {
    var body: some View {
        TabView {
            LibraryView()
                .tabItem {
                    Label("Bibliothèque", systemImage: "music.note.list")
                }
            ImportView()
                .tabItem {
                    Label("Importer", systemImage: "square.and.arrow.down")
                }
            TunerView()
                .tabItem {
                    Label("Accordeur", systemImage: "tuningfork")
                }
        }
    }
}

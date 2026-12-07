import SwiftUI

@main
struct Autogamme: App {
    @StateObject private var store = Store()
    @StateObject private var guitarPro = GuitarProOpener()
    @StateObject private var guitarProExporter = GuitarProExporter()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(store)
                .environmentObject(guitarPro)
                .environmentObject(guitarProExporter)
                .frame(minWidth: 960, minHeight: 640)
                .background(Color.black.opacity(0.85))
        }
        .commands {
            CommandGroup(after: .newItem) {
                Button("Ouvrir un fichier Guitar Pro…") {
                    guitarPro.isImporting = true
                }
                .keyboardShortcut("o", modifiers: .command)
                Button("Exporter en Guitar Pro…") {
                    exportSelectedGeneration()
                }
                .keyboardShortcut("e", modifiers: .command)
                .disabled(store.detailGeneration == nil || guitarProExporter.isExporting)
            }
        }
    }

    private func exportSelectedGeneration() {
        guard let generation = store.detailGeneration else { return }
        guitarProExporter.export(
            title: generation.manifest.title,
            generationDirectory: store.directory(generation),
            enginePath: store.engineExecutablePath
        )
    }
}

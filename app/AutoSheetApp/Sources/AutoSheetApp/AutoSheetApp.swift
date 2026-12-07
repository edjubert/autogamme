import SwiftUI

@main
struct AutoSheetApp: App {
    @StateObject private var store = Store()
    @StateObject private var guitarPro = GuitarProOpener()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(store)
                .environmentObject(guitarPro)
                .frame(minWidth: 960, minHeight: 640)
                .background(Color.black.opacity(0.85))
        }
        .commands {
            // Lecture seule d'un fichier Guitar Pro dans alphaTab.
            CommandGroup(after: .newItem) {
                Button("Ouvrir un fichier Guitar Pro…") {
                    guitarPro.isImporting = true
                }
                .keyboardShortcut("o", modifiers: .command)
            }
        }
    }
}

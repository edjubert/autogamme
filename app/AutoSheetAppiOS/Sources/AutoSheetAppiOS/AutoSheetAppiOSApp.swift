import SwiftUI
import UIKit

/// Objets partagés par les vues et par le délégué d'application, qui doit
/// pouvoir remettre une archive ouverte à l'import sans passer par SwiftUI.
@MainActor
final class AppServices {
    static let shared = AppServices()

    let library = LibraryStore()
    let imports = ImportService()
    let bundleImports = BundleImportService()
    let tunings = TuningStore()

    private init() {}
}

/// Ouverture d'une archive `.autosheet` depuis AirDrop, Mail ou Fichiers.
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        open url: URL,
        options: [UIApplication.OpenURLOptionsKey: Any] = [:]
    ) -> Bool {
        guard url.isFileURL else { return false }
        Task { @MainActor in
            AppServices.shared.bundleImports.submit(url)
        }
        return true
    }
}

@main
struct AutoSheetAppiOSApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    private let services = AppServices.shared

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(services.library)
                .environmentObject(services.imports)
                .environmentObject(services.bundleImports)
                .environmentObject(services.tunings)
                .onOpenURL { url in
                    services.bundleImports.submit(url)
                }
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var imports: ImportService
    @EnvironmentObject private var bundleImports: BundleImportService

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
        // Une archive peut arriver avant l'affichage des vues : la
        // bibliothèque se relit à chaque import terminé.
        .onChange(of: imports.phase) { _, phase in
            if case .finished = phase {
                library.reload()
            }
        }
        .onChange(of: bundleImports.phase) { _, phase in
            if case .finished = phase {
                library.reload()
            }
        }
    }
}

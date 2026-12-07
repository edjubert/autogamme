import SwiftUI
import UIKit

/// Objets partagés par les vues et par le délégué d'application, qui doit
/// pouvoir remettre une archive ouverte à l'import sans passer par SwiftUI.
@MainActor
final class AppServices {
    static let shared: AppServices = {
        resetForUITestsIfNeeded()
        return AppServices()
    }()

    /// Les tests d'interface repartent d'un état propre : sans cela, les
    /// morceaux et accordages laissés par un run précédent faussent les
    /// sélections (plusieurs « Essai UI », accordages en double).
    private static func resetForUITestsIfNeeded() {
        guard ProcessInfo.processInfo.arguments.contains("-UITestReset") else { return }
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        try? FileManager.default.removeItem(at: documents.appendingPathComponent("Autogamme", isDirectory: true))
        try? FileManager.default.removeItem(at: documents.appendingPathComponent("AutoSheet", isDirectory: true))
    }

    let library = LibraryStore()
    let imports = ImportService()
    let bundleImports = BundleImportService()
    let tunings = TuningStore()
    let guitarPro = GuitarProOpener()

    private init() {}

    /// Aiguillage d'une URL entrante : partition Guitar Pro (`.gp3` à `.gp7`)
    /// ou archive `.autogamme`.
    func open(_ url: URL) {
        if GuitarProFormat.supports(url) {
            guitarPro.open(url)
        } else {
            bundleImports.submit(url)
        }
    }

    /// Ouvre la partition GP5 de référence au lancement. Réservé au test
    /// d'interface : le sélecteur de documents ne peut pas y choisir un fichier.
    func openFixtureIfRequested() {
        #if DEBUG
        guard ProcessInfo.processInfo.arguments.contains("-autogamme-fixture-gp5"),
              let url = Bundle.main.url(
                  forResource: "expected_tablature",
                  withExtension: "gp5",
                  subdirectory: "Fixtures"
              )
        else { return }
        guitarPro.open(url)
        #endif
    }
}

/// Ouverture d'une archive `.autogamme` ou d'une partition Guitar Pro depuis
/// AirDrop, Mail ou Fichiers.
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        open url: URL,
        options: [UIApplication.OpenURLOptionsKey: Any] = [:]
    ) -> Bool {
        guard url.isFileURL else { return false }
        Task { @MainActor in
            AppServices.shared.open(url)
        }
        return true
    }
}

@main
struct AutogammeiOSApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    private let services = AppServices.shared

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(services.library)
                .environmentObject(services.imports)
                .environmentObject(services.bundleImports)
                .environmentObject(services.tunings)
                .environmentObject(services.guitarPro)
                .onOpenURL { url in
                    services.open(url)
                }
                .task {
                    services.openFixtureIfRequested()
                }
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var imports: ImportService
    @EnvironmentObject private var bundleImports: BundleImportService
    @EnvironmentObject private var guitarPro: GuitarProOpener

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
        // Le visualiseur s'ouvre en plein écran : sur iPhone une feuille
        // laisserait trop peu de hauteur à la tablature.
        .fullScreenCover(item: $guitarPro.file) { file in
            GuitarProViewerSheet(file: file)
        }
        .alert(
            "Fichier Guitar Pro",
            isPresented: Binding(
                get: { guitarPro.error != nil },
                set: { if !$0 { guitarPro.error = nil } }
            )
        ) {
            Button("OK", role: .cancel) { guitarPro.error = nil }
        } message: {
            Text(guitarPro.error ?? "")
        }
    }
}

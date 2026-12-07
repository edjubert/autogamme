import Foundation

/// Réception d'une archive `.autosheet` ouverte par l'app : AirDrop, Mail,
/// Fichiers (`onOpenURL` et `application(_:open:)`) ou sélecteur de documents.
@MainActor
final class BundleImportService: ObservableObject {
    enum Phase: Equatable {
        case idle
        case importing(String)
        case finished(String)
        case failed(String)
    }

    @Published private(set) var phase: Phase = .idle

    private let importer: BundleImporter
    private var task: Task<Void, Never>?
    /// Les deux chemins système livrent la même URL : on garde de quoi
    /// reconnaître le doublon.
    private var lastSubmission: (url: URL, date: Date)?

    init(importer: BundleImporter = BundleImporter()) {
        self.importer = importer
    }

    var isImporting: Bool {
        if case .importing = phase { return true }
        return false
    }

    func submit(_ url: URL) {
        guard url.isFileURL else { return }
        if let lastSubmission,
           lastSubmission.url == url,
           Date().timeIntervalSince(lastSubmission.date) < 3 {
            return
        }
        lastSubmission = (url, Date())
        begin(url)
    }

    func begin(_ url: URL) {
        task?.cancel()
        phase = .importing(url.lastPathComponent)
        task = Task { [weak self] in
            await self?.run(url)
        }
    }

    private func run(_ url: URL) async {
        // Un fichier reçu d'une autre app arrive avec une autorisation
        // temporaire : sans elle, la lecture échoue.
        let scoped = url.startAccessingSecurityScopedResource()
        defer {
            if scoped { url.stopAccessingSecurityScopedResource() }
        }
        do {
            let title = try await Task.detached(priority: .userInitiated) { [importer] in
                try importer.install(from: url).displayTitle
            }.value
            phase = .finished(title)
        } catch is CancellationError {
            phase = .idle
        } catch {
            phase = Task.isCancelled ? .idle : .failed(Self.message(for: error))
        }
    }

    private static func message(for error: Error) -> String {
        if let localized = error as? LocalizedError, let message = localized.errorDescription {
            return message
        }
        return "Import de l'archive impossible. \(error.localizedDescription)"
    }
}

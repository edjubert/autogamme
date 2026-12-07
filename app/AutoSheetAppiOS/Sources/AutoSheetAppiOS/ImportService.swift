import AutoSheetCore
import Foundation

enum ImportError: LocalizedError {
    case invalidResponse
    case unauthorized
    case notFound(String)
    case http(Int)
    case invalidManifest(String)
    case emptyFile(String)

    var errorDescription: String? {
        switch self {
        case .invalidResponse:
            return "Le serveur a renvoyé une réponse illisible."
        case .unauthorized:
            return "Jeton refusé par le serveur. Relance le transfert depuis l'app macOS."
        case .notFound(let path):
            return "Fichier introuvable sur le serveur : \(path)."
        case .http(let code):
            return "Le serveur a répondu \(code)."
        case .invalidManifest(let reason):
            return "Manifeste invalide. \(reason)"
        case .emptyFile(let name):
            return "Le fichier « \(name) » est vide."
        }
    }
}

/// Télécharge un morceau depuis le serveur HTTP de l'app macOS :
/// manifeste puis chaque fichier annoncé, avec l'en-tête `X-AutoSheet-Token`.
@MainActor
final class ImportService: ObservableObject {
    enum Phase: Equatable {
        case idle
        case downloading(String, progress: Double)
        case finished(String)
        case failed(String)
    }

    @Published private(set) var phase: Phase = .idle

    var isRunning: Bool {
        if case .downloading = phase { return true }
        return false
    }

    private let root: URL
    private let session: URLSession
    private var task: Task<Void, Never>?

    init(root: URL = LibraryStore.root, session: URLSession? = nil) {
        self.root = root
        if let session {
            self.session = session
        } else {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForRequest = 60
            configuration.timeoutIntervalForResource = 600
            self.session = URLSession(configuration: configuration)
        }
    }

    func begin(_ request: ImportRequest) {
        guard !isRunning else { return }
        phase = .downloading("Connexion au serveur…", progress: 0)
        task = Task { [weak self] in
            await self?.run(request)
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
        phase = .idle
    }

    private func run(_ request: ImportRequest) async {
        var incoming: URL?
        do {
            let manifestData = try await fetch(request, path: "manifest.json")
            let manifest: Manifest
            do {
                manifest = try JSONDecoder().decode(Manifest.self, from: manifestData)
            } catch {
                throw ImportError.invalidManifest(error.localizedDescription)
            }
            guard ImportedScore.validate(manifest) else {
                throw ImportError.invalidManifest("Noms de fichiers ou valeurs hors limites.")
            }

            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let staging = root.appendingPathComponent(
                ".incoming-\(UUID().uuidString)", isDirectory: true
            )
            try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
            incoming = staging

            let names = manifest.files.names
            let total = max(names.count, 1)
            for (index, name) in names.enumerated() {
                try Task.checkCancellation()
                phase = .downloading(
                    "Téléchargement de « \(name) »…",
                    progress: Double(index) / Double(total)
                )
                let data = try await fetch(request, path: "files/\(name)")
                guard !data.isEmpty else { throw ImportError.emptyFile(name) }
                try data.write(to: staging.appendingPathComponent(name), options: .atomic)
            }

            try manifestData.write(
                to: staging.appendingPathComponent("manifest.json"), options: .atomic
            )
            let destination = try Self.reserveDirectory(in: root, title: manifest.title)
            try FileManager.default.moveItem(at: staging, to: destination)
            incoming = nil
            phase = .finished(manifest.title)
        } catch is CancellationError {
            phase = .idle
        } catch {
            // URLSession signale une annulation par URLError.cancelled, pas par
            // CancellationError : l'utilisateur a demandé l'arrêt, pas un échec.
            phase = Task.isCancelled ? .idle : .failed(Self.displayMessage(for: error))
        }
        if let incoming {
            try? FileManager.default.removeItem(at: incoming)
        }
    }

    private func fetch(_ request: ImportRequest, path: String) async throws -> Data {
        var url = request.baseURL
        for component in path.split(separator: "/") {
            url.appendPathComponent(String(component))
        }
        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = "GET"
        urlRequest.setValue(request.token, forHTTPHeaderField: ImportRequest.tokenHeader)
        urlRequest.setValue("application/octet-stream", forHTTPHeaderField: "Accept")

        let (data, response) = try await session.data(for: urlRequest)
        guard let http = response as? HTTPURLResponse else {
            throw ImportError.invalidResponse
        }
        switch http.statusCode {
        case 200:
            return data
        case 401, 403:
            throw ImportError.unauthorized
        case 404:
            throw ImportError.notFound(path)
        default:
            throw ImportError.http(http.statusCode)
        }
    }

    /// Dossier cible, dérivé du titre et horodaté pour rester unique.
    static func reserveDirectory(in root: URL, title: String) throws -> URL {
        let slug = folderSlug(title)
        let stamp = DateFormatter.folderStamp.string(from: Date())
        var candidate = root.appendingPathComponent("\(slug)-\(stamp)", isDirectory: true)
        var suffix = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = root.appendingPathComponent("\(slug)-\(stamp)-\(suffix)", isDirectory: true)
            suffix += 1
        }
        return candidate
    }

    /// « Koyunbaba op. 19 » devient `koyunbaba-op-19`.
    static func folderSlug(_ title: String) -> String {
        let folded = title
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "fr_FR"))
            .lowercased()
        var slug = ""
        var lastWasDash = false
        for character in folded {
            if character.isASCII, character.isLetter || character.isNumber {
                slug.append(character)
                lastWasDash = false
            } else if !lastWasDash, !slug.isEmpty {
                slug.append("-")
                lastWasDash = true
            }
            if slug.count >= 40 { break }
        }
        while slug.hasSuffix("-") {
            slug.removeLast()
        }
        return slug.isEmpty ? "morceau" : slug
    }

    private static func displayMessage(for error: Error) -> String {
        if let localized = error as? LocalizedError, let message = localized.errorDescription {
            return message
        }
        return "Import impossible. \(error.localizedDescription)"
    }
}

private extension DateFormatter {
    static let folderStamp: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter
    }()
}

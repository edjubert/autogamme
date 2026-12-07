import AutogammeCore
import Combine
import Foundation
import Network

/// Contrat de transfert entre l'app macOS et l'app iPhone compagnon : schéma de
/// l'URL scannée, en-tête du jeton et routes servies.
enum ShareProtocol {
    /// En-tête HTTP exigé sur chaque requête, porteur du jeton du serveur.
    static let tokenHeader = "X-Autogamme-Token"
    /// Schéma de l'URL encodée dans le QR code.
    static let scheme = "autogamme"
    /// Manifeste de la génération, servi à la racine.
    static let manifestName = "manifest.json"
    static let manifestPath = "/" + manifestName
    /// Préfixe des fichiers de la génération.
    static let filesPrefix = "/files/"

    /// Charge utile du QR code : `autogamme://import?base=…&token=…`.
    static func payload(base: URL, token: String) -> String {
        "\(scheme)://import?base=\(base.absoluteString)&token=\(token)"
    }
}

/// Route reconnue par le serveur de partage.
enum ShareRoute: Equatable {
    case manifest
    case file(String)

    /// Route d'un chemin de requête, nil si le chemin est inconnu ou s'il
    /// désigne autre chose qu'un nom de fichier simple.
    static func parse(path: String) -> ShareRoute? {
        let trimmed = path.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
            .first.map(String.init) ?? path
        if trimmed == ShareProtocol.manifestPath { return .manifest }
        guard trimmed.hasPrefix(ShareProtocol.filesPrefix) else { return nil }
        let component = String(trimmed.dropFirst(ShareProtocol.filesPrefix.count))
        guard let name = fileName(fromPathComponent: component) else { return nil }
        return .file(name)
    }

    /// Nom de fichier simple : pas de séparateur de dossier, pas de remontée
    /// (`..`), pas de nom caché. Le composant est décodé avant contrôle, pour
    /// refuser aussi `%2e%2e%2f`.
    static func fileName(fromPathComponent component: String) -> String? {
        guard let decoded = component.removingPercentEncoding, !decoded.isEmpty else { return nil }
        guard decoded != ".", decoded != "..", !decoded.hasPrefix(".") else { return nil }
        guard !decoded.contains("/"), !decoded.contains("\\"), !decoded.contains("\0") else { return nil }
        return decoded
    }
}

/// Requête HTTP lue sur une connexion de partage.
struct ShareRequest: Equatable {
    let method: String
    let path: String
    let headers: [String: String]

    func header(_ name: String) -> String? {
        headers[name.lowercased()]
    }
}

/// Lecture des en-têtes d'une requête HTTP/1.1, sans corps.
enum ShareRequestParser {
    /// Borne la lecture : au-delà, la requête est refusée sans être lue.
    static let maxHeaderBytes = 8 * 1024

    enum Outcome: Equatable {
        case incomplete
        case malformed
        case parsed(ShareRequest)
    }

    static func parse(_ data: Data) -> Outcome {
        let separator = Data("\r\n\r\n".utf8)
        guard let range = data.range(of: separator) else {
            return data.count > maxHeaderBytes ? .malformed : .incomplete
        }
        guard let text = String(data: data[data.startIndex..<range.lowerBound], encoding: .utf8) else {
            return .malformed
        }
        var lines = text.components(separatedBy: "\r\n")
        guard !lines.isEmpty else { return .malformed }
        let requestLine = lines.removeFirst().split(separator: " ", omittingEmptySubsequences: true)
        guard requestLine.count == 3, requestLine[2].hasPrefix("HTTP/") else { return .malformed }
        let path = String(requestLine[1])
        guard path.hasPrefix("/") else { return .malformed }
        var headers: [String: String] = [:]
        for line in lines where !line.isEmpty {
            guard let colon = line.firstIndex(of: ":") else { return .malformed }
            let name = line[line.startIndex..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty else { return .malformed }
            headers[name] = value
        }
        return .parsed(ShareRequest(
            method: String(requestLine[0]).uppercased(),
            path: path,
            headers: headers
        ))
    }
}

/// Réponse HTTP prête à être écrite sur la connexion.
struct ShareResponse: Equatable {
    enum Content: Equatable {
        case data(Data)
        case file(URL)
        case empty
    }

    let status: Int
    let reason: String
    let headers: [String: String]
    let content: Content

    /// En-têtes effectifs, complétés par ce que le protocole impose.
    var allHeaders: [String: String] {
        var headers = self.headers
        // Une réponse par connexion : l'iPhone ouvre une requête par fichier.
        headers["Connection"] = "close"
        headers["Cache-Control"] = "no-store"
        headers["Server"] = "Autogamme"
        return headers
    }

    /// Ligne de statut et en-têtes, encodés tels quels.
    var encodedHead: Data {
        let headers = allHeaders
        let lines = ["HTTP/1.1 \(status) \(reason)"]
            + headers.keys.sorted().map { "\($0): \(headers[$0]!)" }
            + ["", ""]
        return Data(lines.joined(separator: "\r\n").utf8)
    }

    /// Réponse en texte brut, pour les erreurs.
    static func text(
        status: Int,
        reason: String,
        message: String,
        headers: [String: String] = [:]
    ) -> ShareResponse {
        let body = Data((message + "\r\n").utf8)
        var headers = headers
        headers["Content-Type"] = "text/plain; charset=utf-8"
        headers["Content-Length"] = String(body.count)
        return ShareResponse(status: status, reason: reason, headers: headers, content: .data(body))
    }
}

/// Répond aux requêtes à partir du dossier d'une génération : son manifeste et
/// les fichiers qu'il cite. Tout le reste est refusé.
struct ShareResponder {
    let directory: URL
    let token: String
    let manifestJSON: Data
    /// Noms servis, dans l'ordre du manifeste.
    let fileNames: [String]
    private let allowed: Set<String>

    init(directory: URL, token: String, manifestJSON: Data, fileNames: [String]) {
        self.directory = directory
        self.token = token
        self.manifestJSON = manifestJSON
        self.fileNames = fileNames
        allowed = Set(fileNames)
    }

    /// Charge le manifeste du dossier et la liste des fichiers qu'il autorise.
    init(directory: URL, token: String) throws {
        let manifestURL = directory.appendingPathComponent(ShareProtocol.manifestName)
        let data: Data
        do {
            data = try Data(contentsOf: manifestURL)
        } catch {
            throw ShareServerError.missingManifest
        }
        guard let manifest = try? JSONDecoder().decode(Manifest.self, from: data) else {
            throw ShareServerError.invalidManifest
        }
        let names = manifest.files.names.filter { ShareRoute.fileName(fromPathComponent: $0) != nil }
        self.init(directory: directory, token: token, manifestJSON: data, fileNames: names)
    }

    func respond(to request: ShareRequest) -> ShareResponse {
        guard request.method == "GET" else {
            return .text(
                status: 405,
                reason: "Method Not Allowed",
                message: "Méthode non autorisée.",
                headers: ["Allow": "GET"]
            )
        }
        guard ShareResponder.authorizes(request.header(ShareProtocol.tokenHeader), token: token) else {
            return .text(status: 401, reason: "Unauthorized", message: "Jeton absent ou invalide.")
        }
        guard let route = ShareRoute.parse(path: request.path) else { return notFound() }
        switch route {
        case .manifest:
            return ShareResponse(
                status: 200,
                reason: "OK",
                headers: [
                    "Content-Type": "application/json; charset=utf-8",
                    "Content-Length": String(manifestJSON.count),
                ],
                content: .data(manifestJSON)
            )
        case .file(let name):
            // Un nom absent du manifeste est refusé même si le fichier existe
            // sur le disque : aucun autre fichier du dossier n'est exposé.
            guard allowed.contains(name) else { return notFound() }
            let url = directory.appendingPathComponent(name)
            guard let size = ShareResponder.size(of: url) else { return notFound() }
            return ShareResponse(
                status: 200,
                reason: "OK",
                headers: [
                    "Content-Type": ShareResponder.contentType(for: name),
                    "Content-Length": String(size),
                ],
                content: .file(url)
            )
        }
    }

    private func notFound() -> ShareResponse {
        .text(status: 404, reason: "Not Found", message: "Ressource inconnue.")
    }

    /// Jeton attendu, comparé sans sortie anticipée sur la première différence.
    static func authorizes(_ provided: String?, token: String) -> Bool {
        guard let provided else { return false }
        let candidate = provided.trimmingCharacters(in: .whitespaces)
        guard candidate.utf8.count == token.utf8.count else { return false }
        return zip(candidate.utf8, token.utf8).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0
    }

    static func size(of url: URL) -> Int64? {
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              values.isRegularFile == true,
              let size = values.fileSize else { return nil }
        return Int64(size)
    }

    static func contentType(for name: String) -> String {
        switch (name as NSString).pathExtension.lowercased() {
        case "json": "application/json; charset=utf-8"
        case "wav": "audio/wav"
        case "mid", "midi": "audio/midi"
        case "musicxml": "application/vnd.recordare.musicxml+xml"
        case "xml": "application/xml"
        case "svg": "image/svg+xml"
        case "pdf": "application/pdf"
        case "tab", "txt": "text/plain; charset=utf-8"
        default: "application/octet-stream"
        }
    }
}

enum ShareServerError: LocalizedError {
    case missingManifest
    case invalidManifest
    case missingPort
    case noLocalAddress
    case stopped

    var errorDescription: String? {
        switch self {
        case .missingManifest: "Le manifeste de la génération est absent ou illisible."
        case .invalidManifest: "Le manifeste de la génération est invalide."
        case .missingPort: "Le serveur de partage n’a pas obtenu de port local."
        case .noLocalAddress: "Aucune adresse réseau locale. Connecte le Mac à un réseau Wi-Fi ou Ethernet."
        case .stopped: "Le partage a été arrêté."
        }
    }
}

/// Une connexion de partage : lit une requête, écrit la réponse, ferme.
final class ShareConnection {
    enum Event {
        case servedManifest
        case servedFile(String)
        case closed
    }

    private static let chunkSize = 256 * 1024

    private let connection: NWConnection
    private let responder: ShareResponder
    private let queue: DispatchQueue
    private var buffer = Data()
    private var isClosed = false

    /// Appelé depuis la file du serveur, jamais depuis la file principale.
    var onEvent: ((Event) -> Void)?

    init(connection: NWConnection, responder: ShareResponder, queue: DispatchQueue) {
        self.connection = connection
        self.responder = responder
        self.queue = queue
    }

    func start() {
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready:
                self?.receive()
            case .failed, .cancelled:
                self?.close()
            default:
                break
            }
        }
        connection.start(queue: queue)
    }

    func cancel() {
        connection.cancel()
        close()
    }

    private func close() {
        guard !isClosed else { return }
        isClosed = true
        onEvent?(.closed)
    }

    private func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16 * 1024) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if let data {
                buffer.append(data)
            }
            switch ShareRequestParser.parse(buffer) {
            case .parsed(let request):
                respond(to: request)
            case .malformed:
                write(.text(status: 400, reason: "Bad Request", message: "Requête HTTP invalide."), route: nil)
            case .incomplete:
                if isComplete || error != nil {
                    write(.text(status: 400, reason: "Bad Request", message: "Requête HTTP incomplète."), route: nil)
                } else {
                    receive()
                }
            }
        }
    }

    private func respond(to request: ShareRequest) {
        let route = ShareRoute.parse(path: request.path)
        write(responder.respond(to: request), route: route)
    }

    private func write(_ response: ShareResponse, route: ShareRoute?) {
        let succeeded = response.status == 200
        Task {
            guard await send(response.encodedHead) else { return finish() }
            switch response.content {
            case .empty:
                break
            case .data(let data):
                if !data.isEmpty {
                    guard await send(data) else { return finish() }
                }
            case .file(let url):
                guard await stream(url) else { return finish() }
            }
            if succeeded {
                switch route {
                case .manifest:
                    onEvent?(.servedManifest)
                case .file(let name):
                    onEvent?(.servedFile(name))
                case nil:
                    break
                }
            }
            finish()
        }
    }

    private func stream(_ url: URL) async -> Bool {
        do {
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            while true {
                guard let chunk = try handle.read(upToCount: Self.chunkSize), !chunk.isEmpty else { break }
                guard await send(chunk) else { return false }
            }
            return true
        } catch {
            return false
        }
    }

    private func send(_ data: Data) async -> Bool {
        await withCheckedContinuation { continuation in
            connection.send(
                content: data,
                contentContext: .defaultMessage,
                isComplete: false,
                completion: .contentProcessed { error in
                    continuation.resume(returning: error == nil)
                }
            )
        }
    }

    /// Signale la fin du flux après les données déjà remises au transport.
    private func finish() {
        connection.send(
            content: nil,
            contentContext: .defaultMessage,
            isComplete: true,
            completion: .contentProcessed { [weak self] _ in
                self?.connection.cancel()
                self?.close()
            }
        )
    }
}

/// Serveur HTTP éphémère qui expose le manifeste d'une génération et ses
/// fichiers à l'iPhone, sur le réseau local, pendant le temps du partage.
@MainActor
final class ShareServer: ObservableObject {
    enum State: Equatable {
        case idle
        case waiting
        case transferring
        case finished
        case stopped
        case failed(String)

        var label: String {
            switch self {
            case .idle: "Préparation…"
            case .waiting: "En attente de l’iPhone"
            case .transferring: "Transfert en cours"
            case .finished: "Transfert terminé"
            case .stopped: "Partage arrêté"
            case .failed(let message): message
            }
        }

        var isActive: Bool {
            switch self {
            case .idle, .waiting, .transferring: true
            case .finished, .stopped, .failed: false
            }
        }
    }

    @Published private(set) var state: State = .idle
    /// URL de base annoncée à l'iPhone, nil tant que le serveur n'écoute pas.
    @Published private(set) var baseURL: URL?

    let token: String

    private let directory: URL
    private let host: String?
    private let timeout: TimeInterval
    private let queue = DispatchQueue(label: "com.autogamme.share")
    private var responder: ShareResponder?
    private var listener: NWListener?
    private var connections: [UUID: ShareConnection] = [:]
    private var servedFiles: Set<String> = []
    private var timeoutTask: Task<Void, Never>?
    private var startResult: Result<URL, Error>?
    private var startContinuation: CheckedContinuation<URL, Error>?

    /// `host` force l'adresse annoncée (tests sur la boucle locale) et
    /// `timeout` la durée de vie du serveur avant arrêt automatique.
    init(directory: URL, token: String = UUID().uuidString, host: String? = nil, timeout: TimeInterval = 600) {
        self.directory = directory
        self.token = token
        self.host = host
        self.timeout = timeout
    }

    deinit {
        timeoutTask?.cancel()
        listener?.cancel()
        for connection in connections.values {
            connection.cancel()
        }
    }

    /// Démarre l'écoute sur un port libre et renvoie l'URL de base du QR code.
    @discardableResult
    func start() async throws -> URL {
        if let startResult { return try startResult.get() }
        if let baseURL, listener != nil { return baseURL }

        let responder: ShareResponder
        do {
            responder = try ShareResponder(directory: directory, token: token)
        } catch {
            fail(error)
            throw error
        }
        self.responder = responder

        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        parameters.includePeerToPeer = false

        let listener: NWListener
        do {
            listener = try NWListener(using: parameters, on: .any)
        } catch {
            fail(error)
            throw error
        }
        self.listener = listener
        listener.stateUpdateHandler = { [weak self] newState in
            Task { @MainActor [weak self] in self?.handle(newState) }
        }
        listener.newConnectionHandler = { [weak self] connection in
            Task { @MainActor [weak self] in self?.accept(connection) }
        }
        listener.start(queue: queue)

        if let startResult { return try startResult.get() }
        return try await withCheckedThrowingContinuation { continuation in
            if let startResult = self.startResult {
                continuation.resume(with: startResult)
            } else {
                startContinuation = continuation
            }
        }
    }

    /// Arrête l'écoute et ferme les connexions ouvertes. L'état `.finished`
    /// est conservé pour que la feuille affiche la fin du transfert.
    func stop() {
        timeoutTask?.cancel()
        timeoutTask = nil
        listener?.cancel()
        listener = nil
        for connection in connections.values {
            connection.cancel()
        }
        connections.removeAll()
        // Un `start()` encore en vol se termine sur cet arrêt.
        if let continuation = startContinuation {
            startContinuation = nil
            startResult = .failure(ShareServerError.stopped)
            continuation.resume(throwing: ShareServerError.stopped)
        }
        if case .failed = state { return }
        if state != .finished {
            state = .stopped
        }
    }

    private func handle(_ newState: NWListener.State) {
        switch newState {
        case .ready:
            // Arrêt demandé entre `start()` et l'écoute effective.
            guard state == .idle else { return }
            guard let listener, let port = listener.port else {
                fail(ShareServerError.missingPort)
                return
            }
            guard let address = host ?? LocalAddress.ipv4() else {
                fail(ShareServerError.noLocalAddress)
                return
            }
            guard let base = URL(string: "http://\(address):\(port.rawValue)") else {
                fail(ShareServerError.missingPort)
                return
            }
            baseURL = base
            state = .waiting
            scheduleTimeout()
            resolveStart(.success(base))
        case .failed(let error):
            fail(error)
        case .cancelled:
            if state.isActive {
                state = .stopped
            }
        default:
            break
        }
    }

    private func accept(_ connection: NWConnection) {
        guard let responder else {
            connection.cancel()
            return
        }
        let id = UUID()
        let handler = ShareConnection(connection: connection, responder: responder, queue: queue)
        handler.onEvent = { [weak self] event in
            Task { @MainActor [weak self] in self?.handle(event, from: id) }
        }
        connections[id] = handler
        handler.start()
    }

    private func handle(_ event: ShareConnection.Event, from id: UUID) {
        switch event {
        case .servedManifest:
            if state == .idle || state == .waiting {
                state = .transferring
            }
        case .servedFile(let name):
            servedFiles.insert(name)
            if state == .idle || state == .waiting {
                state = .transferring
            }
            // Tous les fichiers du manifeste sont partis : le partage a rempli
            // son contrat et s'arrête seul.
            if let responder, responder.fileNames.allSatisfy({ servedFiles.contains($0) }) {
                state = .finished
                stop()
            }
        case .closed:
            connections[id] = nil
        }
    }

    private func scheduleTimeout() {
        guard timeout > 0 else { return }
        let nanoseconds = UInt64(timeout * 1_000_000_000)
        timeoutTask?.cancel()
        timeoutTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: nanoseconds)
            guard !Task.isCancelled else { return }
            self?.stop()
        }
    }

    private func resolveStart(_ result: Result<URL, Error>) {
        startResult = result
        if let continuation = startContinuation {
            startContinuation = nil
            continuation.resume(with: result)
        }
    }

    private func fail(_ error: Error) {
        state = .failed(error.localizedDescription)
        resolveStart(.failure(error))
        timeoutTask?.cancel()
        timeoutTask = nil
        listener?.cancel()
        listener = nil
    }
}

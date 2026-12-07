import Foundation
import Network

/// Serveur HTTP minimal pour les tests : sert un manifeste et les fichiers
/// annoncés, exige l'en-tête `X-AutoSheet-Token` sur chaque requête.
final class TestHTTPServer {
    struct Route {
        let path: String
        let data: Data
        let contentType: String

        init(path: String, data: Data, contentType: String = "application/octet-stream") {
            self.path = path
            self.data = data
            self.contentType = contentType
        }
    }

    enum ServerError: Error {
        case notReady
    }

    private let listener: NWListener
    private let routes: [String: Route]
    private let token: String
    private let queue = DispatchQueue(label: "com.autosheet.test.server")

    private let lock = NSLock()
    private var log: [(path: String, token: String?)] = []

    private(set) var port: UInt16 = 0

    init(token: String, routes: [Route]) throws {
        self.token = token
        self.routes = Dictionary(uniqueKeysWithValues: routes.map { ($0.path, $0) })

        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        let listener = try NWListener(using: parameters, on: .any)
        self.listener = listener

        let ready = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { state in
            switch state {
            case .ready:
                ready.signal()
            case .failed, .cancelled:
                ready.signal()
            default:
                break
            }
        }
        listener.newConnectionHandler = { [weak self] connection in
            self?.handle(connection)
        }
        listener.start(queue: queue)

        guard ready.wait(timeout: .now() + 5) == .success, let boundPort = listener.port else {
            listener.cancel()
            throw ServerError.notReady
        }
        port = boundPort.rawValue
    }

    deinit {
        stop()
    }

    func stop() {
        listener.cancel()
    }

    var baseURL: URL {
        URL(string: "http://127.0.0.1:\(port)")!
    }

    /// Chemins reçus, avec le jeton présenté (nil si l'en-tête manquait).
    var recordedRequests: [(path: String, token: String?)] {
        lock.lock()
        defer { lock.unlock() }
        return log
    }

    private func record(_ path: String, token: String?) {
        lock.lock()
        log.append((path, token))
        lock.unlock()
    }

    private func handle(_ connection: NWConnection) {
        connection.start(queue: queue)
        receive(connection, buffer: Data())
    }

    private func receive(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
            guard let self else {
                connection.cancel()
                return
            }
            var buffer = buffer
            if let data {
                buffer.append(data)
            }
            if let headerEnd = buffer.range(of: Data("\r\n\r\n".utf8)) {
                let head = String(decoding: buffer[..<headerEnd.lowerBound], as: UTF8.self)
                let response = self.response(for: head)
                connection.send(content: response, completion: .contentProcessed { _ in
                    connection.cancel()
                })
                return
            }
            if error != nil || isComplete {
                connection.cancel()
                return
            }
            self.receive(connection, buffer: buffer)
        }
    }

    private func response(for head: String) -> Data {
        let lines = head.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else {
            return Self.build(status: 400, reason: "Bad Request", body: Data(), contentType: "text/plain")
        }
        let parts = requestLine.split(separator: " ")
        guard parts.count >= 2 else {
            return Self.build(status: 400, reason: "Bad Request", body: Data(), contentType: "text/plain")
        }
        let rawPath = String(parts[1])
        let path = rawPath.split(separator: "?").first.map(String.init) ?? rawPath

        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let separator = line.firstIndex(of: ":") else { continue }
            let name = line[..<separator].lowercased()
            let value = line[line.index(after: separator)...].trimmingCharacters(in: .whitespaces)
            headers[name] = value
        }
        let presented = headers["x-autosheet-token"]
        record(path, token: presented)

        guard presented == token else {
            return Self.build(status: 401, reason: "Unauthorized", body: Data("jeton invalide".utf8), contentType: "text/plain")
        }
        guard let route = routes[path] else {
            return Self.build(status: 404, reason: "Not Found", body: Data("inconnu".utf8), contentType: "text/plain")
        }
        return Self.build(status: 200, reason: "OK", body: route.data, contentType: route.contentType)
    }

    private static func build(status: Int, reason: String, body: Data, contentType: String) -> Data {
        var response = Data("HTTP/1.1 \(status) \(reason)\r\n".utf8)
        response.append(Data("Content-Type: \(contentType)\r\n".utf8))
        response.append(Data("Content-Length: \(body.count)\r\n".utf8))
        response.append(Data("Connection: close\r\n\r\n".utf8))
        response.append(body)
        return response
    }
}

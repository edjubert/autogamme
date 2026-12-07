import AutoSheetCore
import XCTest
@testable import AutoSheetApp

/// Contrat de partage vers l'app iPhone : routes, jeton, QR code et transfert
/// réel sur la boucle locale.
@MainActor
final class ShareServerTests: XCTestCase {
    private let token = "6F9619FF-8B86-D011-B42D-00C04FC964FF"

    // MARK: - Charge utile et routes

    func testPayloadEncodesBaseURLAndToken() {
        let base = URL(string: "http://192.168.1.24:51234")!
        let payload = ShareProtocol.payload(base: base, token: token)
        XCTAssertEqual(
            payload,
            "autosheet://import?base=http://192.168.1.24:51234&token=6F9619FF-8B86-D011-B42D-00C04FC964FF"
        )
    }

    func testRoutesKnownPathsOnly() {
        XCTAssertEqual(ShareRoute.parse(path: "/manifest.json"), .manifest)
        XCTAssertEqual(ShareRoute.parse(path: "/files/audio.wav"), .file("audio.wav"))
        XCTAssertEqual(ShareRoute.parse(path: "/files/tablature.tab?v=2"), .file("tablature.tab"))
        XCTAssertNil(ShareRoute.parse(path: "/"))
        XCTAssertNil(ShareRoute.parse(path: "/history.json"))
        XCTAssertNil(ShareRoute.parse(path: "/files"))
    }

    func testFileNamesRejectTraversalAndHiddenNames() {
        XCTAssertNil(ShareRoute.parse(path: "/files/../manifest.json"))
        XCTAssertNil(ShareRoute.parse(path: "/files/..%2Fmanifest.json"))
        XCTAssertNil(ShareRoute.parse(path: "/files/%2e%2e%2fmanifest.json"))
        XCTAssertNil(ShareRoute.parse(path: "/files/.."))
        XCTAssertNil(ShareRoute.parse(path: "/files/a/b"))
        XCTAssertNil(ShareRoute.parse(path: "/files/"))
        XCTAssertNil(ShareRoute.parse(path: "/files/."))
        XCTAssertNil(ShareRoute.parse(path: "/files/.secret"))
        XCTAssertNil(ShareRoute.parse(path: "/files/%00audio.wav"))
    }

    // MARK: - Jeton

    func testTokenComparesExactValueOnly() {
        XCTAssertTrue(ShareResponder.authorizes(token, token: token))
        XCTAssertTrue(ShareResponder.authorizes("  \(token) ", token: token))
        XCTAssertFalse(ShareResponder.authorizes(nil, token: token))
        XCTAssertFalse(ShareResponder.authorizes("", token: token))
        XCTAssertFalse(ShareResponder.authorizes(token.lowercased(), token: token))
        XCTAssertFalse(ShareResponder.authorizes(String(token.dropLast()), token: token))
        XCTAssertFalse(ShareResponder.authorizes(token + "0", token: token))
    }

    // MARK: - Réponses

    func testManifestRequiresTokenAndMatchingHeader() throws {
        let directory = try makeDirectory()
        let responder = try ShareResponder(directory: directory, token: token)

        let unauthenticated = responder.respond(to: request("/manifest.json"))
        XCTAssertEqual(unauthenticated.status, 401)

        let wrongToken = responder.respond(to: request("/manifest.json", token: "autre"))
        XCTAssertEqual(wrongToken.status, 401)

        let authorized = responder.respond(to: request("/manifest.json", token: token))
        XCTAssertEqual(authorized.status, 200)
        XCTAssertEqual(authorized.allHeaders["Content-Type"], "application/json; charset=utf-8")
        XCTAssertEqual(authorized.allHeaders["Connection"], "close")
        guard case .data(let body) = authorized.content else {
            return XCTFail("Le manifeste doit être servi en mémoire.")
        }
        XCTAssertEqual(body, try Data(contentsOf: directory.appendingPathComponent("manifest.json")))
    }

    func testFileOutsideManifestIsNotFoundEvenWhenPresent() throws {
        let directory = try makeDirectory()
        let responder = try ShareResponder(directory: directory, token: token)

        // secret.txt existe dans le dossier mais n'est pas cité par le manifeste.
        XCTAssertEqual(responder.respond(to: request("/files/secret.txt", token: token)).status, 404)
        XCTAssertEqual(responder.respond(to: request("/files/absent.wav", token: token)).status, 404)
        XCTAssertEqual(responder.respond(to: request("/files/%2e%2e%2fmanifest.json", token: token)).status, 404)
    }

    func testListedFileIsServedWithItsContentType() throws {
        let directory = try makeDirectory()
        let responder = try ShareResponder(directory: directory, token: token)

        let response = responder.respond(to: request("/files/audio.wav", token: token))
        XCTAssertEqual(response.status, 200)
        XCTAssertEqual(response.allHeaders["Content-Type"], "audio/wav")
        XCTAssertEqual(response.allHeaders["Content-Length"], "6")
        guard case .file(let url) = response.content else {
            return XCTFail("Un fichier du manifeste doit être servi depuis le disque.")
        }
        XCTAssertEqual(url, directory.appendingPathComponent("audio.wav"))
    }

    func testNonGetMethodIsRejected() throws {
        let directory = try makeDirectory()
        let responder = try ShareResponder(directory: directory, token: token)

        let response = responder.respond(to: request("/manifest.json", method: "POST", token: token))
        XCTAssertEqual(response.status, 405)
        XCTAssertEqual(response.allHeaders["Allow"], "GET")
    }

    func testEncodedHeadIsAValidStatusLine() throws {
        let directory = try makeDirectory()
        let responder = try ShareResponder(directory: directory, token: token)
        let text = String(decoding: responder.respond(to: request("/absent", token: token)).encodedHead, as: UTF8.self)
        XCTAssertTrue(text.contains("Content-Type: text/plain; charset=utf-8"))

        XCTAssertTrue(text.hasPrefix("HTTP/1.1 404 Not Found\r\n"))
        XCTAssertTrue(text.hasSuffix("\r\n\r\n"))
        XCTAssertTrue(text.contains("\r\nContent-Length: "))
    }

    // MARK: - Lecture des requêtes

    func testRequestParserReadsHeadersCaseInsensitively() {
        let raw = "GET /manifest.json HTTP/1.1\r\nHost: 10.0.0.2\r\nX-AutoSheet-Token: \(token)\r\n\r\n"
        guard case .parsed(let request) = ShareRequestParser.parse(Data(raw.utf8)) else {
            return XCTFail("La requête doit être reconnue.")
        }
        XCTAssertEqual(request.method, "GET")
        XCTAssertEqual(request.path, "/manifest.json")
        XCTAssertEqual(request.header("x-autosheet-token"), token)
        XCTAssertEqual(request.header(ShareProtocol.tokenHeader), token)
    }

    func testRequestParserSeparatesIncompleteAndMalformed() {
        XCTAssertEqual(ShareRequestParser.parse(Data("GET / HTTP/1.1\r\nHost: x".utf8)), .incomplete)
        XCTAssertEqual(ShareRequestParser.parse(Data("n’importe quoi\r\n\r\n".utf8)), .malformed)
        XCTAssertEqual(ShareRequestParser.parse(Data("GET /manifest.json HTTP/1.1\r\nSans deux points\r\n\r\n".utf8)), .malformed)
        XCTAssertEqual(ShareRequestParser.parse(Data("GET manifest.json HTTP/1.1\r\n\r\n".utf8)), .malformed)
    }

    // MARK: - QR code

    func testQRCodeImageIsGeneratedForThePayload() {
        let payload = ShareProtocol.payload(base: URL(string: "http://192.168.1.24:51234")!, token: token)
        guard let image = ShareQRCode.image(for: payload, scale: 1) else {
            return XCTFail("Le QR code doit être généré.")
        }
        XCTAssertEqual(image.width, image.height)
        XCTAssertGreaterThan(image.width, 20)
        XCTAssertNotNil(ShareQRCode.image(for: payload))
    }

    // MARK: - Transfert local

    func testLocalhostTransferServesManifestThenFiles() async throws {
        let directory = try makeDirectory()
        let server = ShareServer(directory: directory, token: token, host: "127.0.0.1", timeout: 10)
        let base = try await server.start()
        defer { server.stop() }
        XCTAssertEqual(server.state, .waiting)

        // Sans jeton, le serveur refuse.
        let anonymous = try await session.data(for: URLRequest(url: url(base, "/manifest.json")))
        XCTAssertEqual(status(anonymous.1), 401)

        // Avec le jeton, le manifeste du dossier arrive tel quel.
        let manifest = try await session.data(for: authorized(base, "/manifest.json"))
        XCTAssertEqual(status(manifest.1), 200)
        XCTAssertEqual(manifest.0, try Data(contentsOf: directory.appendingPathComponent("manifest.json")))

        // Un fichier cité par le manifeste est servi octet pour octet.
        let audio = try await session.data(for: authorized(base, "/files/audio.wav"))
        XCTAssertEqual(status(audio.1), 200)
        XCTAssertEqual(String(decoding: audio.0, as: UTF8.self), "RIFF!!")

        // Un fichier du dossier absent du manifeste reste inaccessible.
        let secret = try await session.data(for: authorized(base, "/files/secret.txt"))
        XCTAssertEqual(status(secret.1), 404)

        // Une remontée de dossier est refusée même encodée.
        let traversal = try await session.data(for: authorized(base, "/files/%2e%2e%2fmanifest.json"))
        XCTAssertEqual(status(traversal.1), 404)

        // Tous les fichiers servis : le serveur s'arrête de lui-même.
        for name in ["transcription.mid", "partition.musicxml", "tablature.tab"] {
            let response = try await session.data(for: authorized(base, "/files/\(name)"))
            XCTAssertEqual(status(response.1), 200)
        }
        let finished = await waitUntil { server.state == .finished }
        XCTAssertTrue(finished)
    }

    func testServerStopsWhenAsked() async throws {
        let directory = try makeDirectory()
        let server = ShareServer(directory: directory, token: token, host: "127.0.0.1", timeout: 10)
        let base = try await server.start()
        XCTAssertEqual(server.baseURL?.absoluteString, base.absoluteString)

        server.stop()
        XCTAssertEqual(server.state, .stopped)

        // L'écoute est bien fermée : la requête ne trouve plus personne.
        var failed = false
        do {
            _ = try await session.data(for: authorized(base, "/manifest.json"))
        } catch {
            failed = true
        }
        XCTAssertTrue(failed)
    }

    func testLargeFileIsStreamedInChunks() async throws {
        let directory = try makeDirectory()
        // Plusieurs morceaux de 256 Ko : le fichier est écrit par tranches.
        let content = Data((0..<700_000).map { UInt8($0 % 251) })
        try content.write(to: directory.appendingPathComponent("audio.wav"))

        let server = ShareServer(directory: directory, token: token, host: "127.0.0.1", timeout: 10)
        let base = try await server.start()
        defer { server.stop() }

        let (data, response) = try await session.data(for: authorized(base, "/files/audio.wav"))
        XCTAssertEqual(status(response), 200)
        XCTAssertEqual(data.count, content.count)
        XCTAssertEqual(data, content)
    }

    func testServerStopsItselfAfterTimeout() async throws {
        let directory = try makeDirectory()
        let server = ShareServer(directory: directory, token: token, host: "127.0.0.1", timeout: 0.3)
        _ = try await server.start()

        let stopped = await waitUntil(timeout: 3) { server.state == .stopped }
        XCTAssertTrue(stopped)
    }

    // MARK: - Outils

    private lazy var session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 10
        return URLSession(configuration: configuration)
    }()

    private func url(_ base: URL, _ path: String) -> URL {
        URL(string: base.absoluteString + path)!
    }

    private func authorized(_ base: URL, _ path: String) -> URLRequest {
        var request = URLRequest(url: url(base, path))
        request.setValue(token, forHTTPHeaderField: ShareProtocol.tokenHeader)
        return request
    }

    private func request(_ path: String, method: String = "GET", token: String? = nil) -> ShareRequest {
        var headers: [String: String] = [:]
        if let token {
            headers[ShareProtocol.tokenHeader.lowercased()] = token
        }
        return ShareRequest(method: method, path: path, headers: headers)
    }

    private func status(_ response: URLResponse) -> Int? {
        (response as? HTTPURLResponse)?.statusCode
    }

    private func waitUntil(timeout: TimeInterval = 5, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        return condition()
    }

    /// Dossier de génération minimal : le manifeste du CLI, ses fichiers, et un
    /// fichier hors manifeste pour vérifier qu'il n'est jamais exposé.
    private func makeDirectory() throws -> URL {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("autosheet-share-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: directory)
        }

        let manifest = """
        {
          "source": "https://www.youtube.com/watch?v=exemple",
          "title": "Koyunbaba",
          "createdAt": "2026-01-15T10:42:00+00:00",
          "files": {
            "audio": "audio.wav",
            "midi": "transcription.mid",
            "musicxml": "partition.musicxml",
            "tab": "tablature.tab"
          },
          "cellMs": 125.0,
          "noteCount": 42
        }
        """
        try Data(manifest.utf8).write(to: directory.appendingPathComponent("manifest.json"))
        try Data("RIFF!!".utf8).write(to: directory.appendingPathComponent("audio.wav"))
        try Data("MThd".utf8).write(to: directory.appendingPathComponent("transcription.mid"))
        try Data("<score/>".utf8).write(to: directory.appendingPathComponent("partition.musicxml"))
        try Data("e|---0---".utf8).write(to: directory.appendingPathComponent("tablature.tab"))
        try Data("privé".utf8).write(to: directory.appendingPathComponent("secret.txt"))
        return directory
    }
}

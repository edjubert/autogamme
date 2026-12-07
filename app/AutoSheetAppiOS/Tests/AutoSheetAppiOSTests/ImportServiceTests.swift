import AutoSheetCore
import XCTest
@testable import AutoSheetAppiOS

@MainActor
final class ImportServiceTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = try TestFixtures.makeTemporaryDirectory()
    }

    override func tearDownWithError() throws {
        TestFixtures.remove(root)
        root = nil
    }

    func testDownloadsManifestAndAnnouncedFiles() async throws {
        let manifest = try TestFixtures.manifestJSON(title: "Koyunbaba op. 19")
        var routes = [
            TestHTTPServer.Route(path: "/manifest.json", data: manifest, contentType: "application/json"),
        ]
        var expected: [String: String] = [:]
        for name in ["audio.wav", "transcription.mid", "partition.musicxml", "tablature.tab"] {
            let content = "contenu de \(name)"
            expected[name] = content
            routes.append(TestHTTPServer.Route(path: "/files/\(name)", data: Data(content.utf8)))
        }
        let server = try TestHTTPServer(token: TestFixtures.token, routes: routes)
        defer { server.stop() }

        let service = ImportService(root: root)
        service.begin(ImportRequest(baseURL: server.baseURL, token: TestFixtures.token))
        let phase = await Self.waitForCompletion(service)

        guard case .finished(let title) = phase else {
            return XCTFail("phase inattendue : \(phase)")
        }
        XCTAssertEqual(title, "Koyunbaba op. 19")

        let folders = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        XCTAssertEqual(folders.count, 1)
        let folder = try XCTUnwrap(folders.first)
        XCTAssertTrue(folder.lastPathComponent.hasPrefix("koyunbaba-op-19-"))
        for (name, content) in expected {
            let data = try Data(contentsOf: folder.appendingPathComponent(name))
            XCTAssertEqual(String(decoding: data, as: UTF8.self), content)
        }
        let stored = try JSONDecoder().decode(
            AutoSheetCore.Manifest.self,
            from: Data(contentsOf: folder.appendingPathComponent("manifest.json"))
        )
        XCTAssertEqual(stored.title, "Koyunbaba op. 19")

        // Le jeton accompagne chaque requête, manifeste puis fichiers.
        let requests = server.recordedRequests
        XCTAssertEqual(requests.count, 5)
        XCTAssertTrue(requests.allSatisfy { $0.token == TestFixtures.token })
    }

    func testRejectsWrongToken() async throws {
        let manifest = try TestFixtures.manifestJSON()
        let server = try TestHTTPServer(
            token: TestFixtures.token,
            routes: [.init(path: "/manifest.json", data: manifest, contentType: "application/json")]
        )
        defer { server.stop() }

        let other = UUID().uuidString
        let service = ImportService(root: root)
        service.begin(ImportRequest(baseURL: server.baseURL, token: other))
        let phase = await Self.waitForCompletion(service)

        guard case .failed(let message) = phase else {
            return XCTFail("phase inattendue : \(phase)")
        }
        XCTAssertTrue(message.contains("Jeton refusé"), message)
        let leftovers = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        XCTAssertEqual(leftovers.count, 0)
    }

    func testRejectsManifestWithTraversalName() async throws {
        var files = TestFixtures.requiredFiles
        files["tab"] = "../tablature.tab"
        let manifest = try TestFixtures.manifestJSON(files: files)
        let server = try TestHTTPServer(
            token: TestFixtures.token,
            routes: [.init(path: "/manifest.json", data: manifest, contentType: "application/json")]
        )
        defer { server.stop() }

        let service = ImportService(root: root)
        service.begin(ImportRequest(baseURL: server.baseURL, token: TestFixtures.token))
        let phase = await Self.waitForCompletion(service)

        guard case .failed(let message) = phase else {
            return XCTFail("phase inattendue : \(phase)")
        }
        XCTAssertTrue(message.contains("Manifeste invalide"), message)
        let leftovers = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        XCTAssertEqual(leftovers.count, 0)
    }

    func testMissingFileLeavesNoPartialFolder() async throws {
        let manifest = try TestFixtures.manifestJSON()
        let server = try TestHTTPServer(
            token: TestFixtures.token,
            routes: [
                .init(path: "/manifest.json", data: manifest, contentType: "application/json"),
                .init(path: "/files/audio.wav", data: Data("a".utf8)),
            ]
        )
        defer { server.stop() }

        let service = ImportService(root: root)
        service.begin(ImportRequest(baseURL: server.baseURL, token: TestFixtures.token))
        let phase = await Self.waitForCompletion(service)

        guard case .failed(let message) = phase else {
            return XCTFail("phase inattendue : \(phase)")
        }
        XCTAssertTrue(message.contains("introuvable"), message)
        // Aucun dossier final ni dossier de transit ne subsiste.
        let leftovers = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        XCTAssertEqual(leftovers.count, 0)
    }

    func testFolderSlug() {
        XCTAssertEqual(ImportService.folderSlug("Koyunbaba op. 19"), "koyunbaba-op-19")
        XCTAssertEqual(ImportService.folderSlug("  Étude n°2 — Sor  "), "etude-n-2-sor")
        XCTAssertEqual(ImportService.folderSlug(""), "morceau")
    }

    private static func waitForCompletion(
        _ service: ImportService,
        timeout: TimeInterval = 10
    ) async -> ImportService.Phase {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if !service.isRunning {
                return service.phase
            }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        return service.phase
    }
}

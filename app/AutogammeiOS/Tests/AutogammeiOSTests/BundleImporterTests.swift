import AutogammeCore
import UniformTypeIdentifiers
import XCTest
@testable import AutogammeiOS

@MainActor
final class BundleImporterTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = try TestFixtures.makeTemporaryDirectory()
    }

    override func tearDownWithError() throws {
        TestFixtures.remove(root)
        root = nil
    }

    func testInstallsArchiveGeneratedByCLI() throws {
        let archive = try fixture("cli")
        let importer = BundleImporter(root: root)
        let score = try importer.install(from: archive)

        XCTAssertEqual(score.displayTitle, "Fixture CLI")
        XCTAssertTrue(score.folderName.hasPrefix("fixture-cli-"))
        XCTAssertEqual(score.directory.deletingLastPathComponent().standardizedFileURL.path,
                       root.standardizedFileURL.path)

        let installed = try FileManager.default.contentsOfDirectory(
            at: score.directory, includingPropertiesForKeys: nil
        )
        XCTAssertEqual(installed.count, 8)
        XCTAssertTrue(installed.contains { $0.lastPathComponent == "manifest.json" })
        XCTAssertTrue(installed.contains { $0.lastPathComponent == "tablature.pdf" })
        XCTAssertEqual(try Data(contentsOf: score.directory.appendingPathComponent("audio.wav")).count, 844)
        XCTAssertNotNil(score.tabPdfURL)
        XCTAssertNotNil(score.partitionSVGURL)
        XCTAssertNotNil(score.audioURL)
        XCTAssertNotNil(score.playbackURL)
        XCTAssertEqual(score.manifest.bpm, 100)
    }

    func testLegacyAutosheetExtensionStillImports() throws {
        let archive = try XCTUnwrap(
            Bundle(for: Self.self).url(
                forResource: "cli",
                withExtension: ScoreBundleArchive.legacyFileExtension
            ),
            "fixture cli.autosheet absente du bundle de tests"
        )
        let score = try BundleImporter(root: root).install(from: archive)
        XCTAssertEqual(score.displayTitle, "Fixture CLI")
    }

    func testInstalledArchiveAppearsInLibrary() throws {
        _ = try BundleImporter(root: root).install(from: try fixture("cli"))
        let store = LibraryStore(root: root)
        XCTAssertEqual(store.scores.map(\.displayTitle), ["Fixture CLI"])
    }

    func testRefusesTraversalEntry() throws {
        let importer = BundleImporter(root: root)
        XCTAssertThrowsError(try importer.install(from: try fixture("traversal"))) { error in
            guard let importError = error as? BundleImportError,
                  case .unsafeEntry = importError else {
                return XCTFail("erreur inattendue : \(error)")
            }
        }
        // Rien n'a été installé ni écrit à côté du dossier cible.
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(
            at: root, includingPropertiesForKeys: nil
        ).count, 0)
        let escaped = root.deletingLastPathComponent().appendingPathComponent("evil.txt")
        XCTAssertFalse(FileManager.default.fileExists(atPath: escaped.path))
        XCTAssertFalse(Self.hasTransitFolder())
    }

    func testRefusesMissingManifest() throws {
        let importer = BundleImporter(root: root)
        XCTAssertThrowsError(try importer.install(from: try fixture("missing-manifest"))) { error in
            XCTAssertEqual(error as? BundleImportError, .missingManifest)
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(
            at: root, includingPropertiesForKeys: nil
        ).count, 0)
        XCTAssertFalse(Self.hasTransitFolder())
    }

    func testRefusesMissingAnnouncedFile() throws {
        let importer = BundleImporter(root: root)
        XCTAssertThrowsError(try importer.install(from: try fixture("missing-file"))) { error in
            guard let importError = error as? BundleImportError,
                  case .missingFile = importError else {
                return XCTFail("erreur inattendue : \(error)")
            }
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(
            at: root, includingPropertiesForKeys: nil
        ).count, 0)
        XCTAssertFalse(Self.hasTransitFolder())
    }

    func testRefusesEmptyArchive() throws {
        let importer = BundleImporter(root: root)
        XCTAssertThrowsError(try importer.install(from: try fixture("empty"))) { error in
            XCTAssertEqual(error as? BundleImportError, .emptyArchive)
        }
    }

    func testRefusesPlainFile() throws {
        let notAnArchive = root.appendingPathComponent("notes.txt")
        try Data("pas une archive".utf8).write(to: notAnArchive)
        let importer = BundleImporter(root: root)
        XCTAssertThrowsError(try importer.install(from: notAnArchive)) { error in
            XCTAssertEqual(error as? BundleImportError, .unreadableArchive)
        }
    }

    func testSafeEntryNames() {
        XCTAssertTrue(BundleImporter.isSafeEntryName("manifest.json"))
        XCTAssertTrue(BundleImporter.isSafeEntryName("tablature.pdf"))
        XCTAssertFalse(BundleImporter.isSafeEntryName(""))
        XCTAssertFalse(BundleImporter.isSafeEntryName(".."))
        XCTAssertFalse(BundleImporter.isSafeEntryName("../evil.txt"))
        XCTAssertFalse(BundleImporter.isSafeEntryName("dossier/fichier"))
        XCTAssertFalse(BundleImporter.isSafeEntryName("dossier\\fichier"))
        XCTAssertFalse(BundleImporter.isSafeEntryName(".hidden"))
    }

    func testDocumentTypeIsDeclared() {
        let type = UTType(filenameExtension: ScoreBundleArchive.fileExtension)
        XCTAssertEqual(type?.identifier, ScoreBundleArchive.typeIdentifier)

        let info = Bundle.main
        let documentTypes = info.object(forInfoDictionaryKey: "CFBundleDocumentTypes") as? [[String: Any]]
        let identifiers = documentTypes?.flatMap { $0["LSItemContentTypes"] as? [String] ?? [] } ?? []
        XCTAssertTrue(identifiers.contains(ScoreBundleArchive.typeIdentifier))
        XCTAssertEqual(info.object(forInfoDictionaryKey: "LSSupportsOpeningDocumentsInPlace") as? Bool, true)
    }

    private func fixture(_ name: String) throws -> URL {
        try XCTUnwrap(
            Bundle(for: Self.self).url(forResource: name, withExtension: "autogamme"),
            "fixture \(name).autogamme absente du bundle de tests"
        )
    }

    private static func hasTransitFolder() -> Bool {
        let contents = (try? FileManager.default.contentsOfDirectory(
            at: FileManager.default.temporaryDirectory, includingPropertiesForKeys: nil
        )) ?? []
        return contents.contains { $0.lastPathComponent.hasPrefix("Autogamme-Archive-") }
    }
}

@MainActor
final class BundleImportServiceTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = try TestFixtures.makeTemporaryDirectory()
    }

    override func tearDownWithError() throws {
        TestFixtures.remove(root)
        root = nil
    }

    func testImportsArchiveAndPublishesTitle() async throws {
        let archive = try XCTUnwrap(
            Bundle(for: Self.self).url(forResource: "cli", withExtension: "autogamme")
        )
        let service = BundleImportService(importer: BundleImporter(root: root))
        service.begin(archive)

        let phase = await Self.waitForCompletion(service)
        XCTAssertEqual(phase, .finished("Fixture CLI"))
        XCTAssertEqual(LibraryStore(root: root).scores.count, 1)
    }

    func testPublishesRefusalMessage() async throws {
        let archive = try XCTUnwrap(
            Bundle(for: Self.self).url(forResource: "traversal", withExtension: "autogamme")
        )
        let service = BundleImportService(importer: BundleImporter(root: root))
        service.begin(archive)

        let phase = await Self.waitForCompletion(service)
        guard case .failed(let message) = phase else {
            return XCTFail("l'import devait échouer")
        }
        XCTAssertTrue(message.contains("Chemin refusé"), message)
    }

    func testSubmitIgnoresDuplicateDelivery() async throws {
        let archive = try XCTUnwrap(
            Bundle(for: Self.self).url(forResource: "cli", withExtension: "autogamme")
        )
        let service = BundleImportService(importer: BundleImporter(root: root))
        // `onOpenURL` et `application(_:open:)` livrent la même URL.
        service.submit(archive)
        service.submit(archive)

        _ = await Self.waitForCompletion(service)
        XCTAssertEqual(LibraryStore(root: root).scores.count, 1)
    }

    private static func waitForCompletion(
        _ service: BundleImportService,
        timeout: TimeInterval = 10
    ) async -> BundleImportService.Phase {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if !service.isImporting {
                return service.phase
            }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        return service.phase
    }
}

import AutoSheetCore
import XCTest
@testable import AutoSheetAppiOS

@MainActor
final class LibraryStoreTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = try TestFixtures.makeTemporaryDirectory()
    }

    override func tearDownWithError() throws {
        TestFixtures.remove(root)
        root = nil
    }

    func testReadsManifestFoldersAndSortsByDate() throws {
        let older = try makeScore(folder: "a", title: "Ancien", createdAt: "2025-01-01T10:00:00+00:00")
        let newer = try makeScore(folder: "b", title: "Récent", createdAt: "2026-05-05T10:00:00+00:00")
        XCTAssertTrue(FileManager.default.fileExists(atPath: older.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: newer.path))

        let store = LibraryStore(root: root)
        XCTAssertEqual(store.scores.map(\.displayTitle), ["Récent", "Ancien"])
        XCTAssertNil(store.errorMessage)
        XCTAssertNotNil(store.scores.first?.createdAt)
    }

    func testSkipsFolderWithoutManifest() throws {
        _ = try makeScore(folder: "ok", title: "Valide")
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("casse"), withIntermediateDirectories: true
        )
        try TestFixtures.write("{ pas du json", to: root.appendingPathComponent("casse"), name: "manifest.json")

        let store = LibraryStore(root: root)
        XCTAssertEqual(store.scores.count, 1)
        XCTAssertEqual(store.errorMessage, "1 dossier(s) sans manifeste lisible ignoré(s).")
    }

    func testFileURLStaysInsideFolder() throws {
        let manifestURL = try makeScore(folder: "ok", title: "Valide")
        let store = LibraryStore(root: root)
        let score = try XCTUnwrap(store.scores.first)
        XCTAssertNotNil(score.audioURL)
        XCTAssertNil(score.fileURL("../manifest.json"))
        XCTAssertEqual(manifestURL.lastPathComponent, "manifest.json")
    }

    private func makeScore(
        folder: String,
        title: String,
        createdAt: String = "2026-01-02T03:04:05+00:00"
    ) throws -> URL {
        let directory = root.appendingPathComponent(folder, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let manifest = try TestFixtures.manifestJSON(title: title, createdAt: createdAt)
        try manifest.write(to: directory.appendingPathComponent("manifest.json"))
        for name in TestFixtures.requiredFiles.values {
            try TestFixtures.write("x", to: directory, name: name)
        }
        return directory.appendingPathComponent("manifest.json")
    }
}

final class ImportedScoreValidationTests: XCTestCase {
    func testFileNameValidation() {
        XCTAssertTrue(ImportedScore.isFileName("tablature.pdf"))
        XCTAssertFalse(ImportedScore.isFileName(""))
        XCTAssertFalse(ImportedScore.isFileName(".."))
        XCTAssertFalse(ImportedScore.isFileName("../secret"))
        XCTAssertFalse(ImportedScore.isFileName("dossier/fichier"))
        XCTAssertFalse(ImportedScore.isFileName("dossier\\fichier"))
    }

    func testManifestValidation() {
        let base = Manifest(
            source: "test",
            title: "Essai",
            createdAt: "2026-01-02T03:04:05+00:00",
            files: ManifestFiles(audio: "audio.wav", midi: "t.mid", musicxml: "p.musicxml", tab: "t.tab"),
            cellMs: 100,
            noteCount: 5
        )
        XCTAssertTrue(ImportedScore.validate(base))
        XCTAssertFalse(ImportedScore.validate(Manifest(
            source: base.source, title: base.title, createdAt: base.createdAt, files: base.files,
            cellMs: 0, noteCount: base.noteCount
        )))
        XCTAssertFalse(ImportedScore.validate(Manifest(
            source: base.source, title: base.title, createdAt: base.createdAt, files: base.files,
            cellMs: base.cellMs, noteCount: -1
        )))
        XCTAssertFalse(ImportedScore.validate(Manifest(
            source: base.source, title: base.title, createdAt: base.createdAt,
            files: ManifestFiles(audio: "../audio.wav", midi: "t.mid", musicxml: "p.musicxml", tab: "t.tab"),
            cellMs: base.cellMs, noteCount: base.noteCount
        )))
    }

    func testManifestDateParsing() {
        XCTAssertNotNil(ManifestDate.parse("2026-12-07T12:32:30.727922+00:00"))
        XCTAssertNotNil(ManifestDate.parse("2026-12-07T12:32:30+00:00"))
        XCTAssertNil(ManifestDate.parse("7 décembre 2026"))
    }
}

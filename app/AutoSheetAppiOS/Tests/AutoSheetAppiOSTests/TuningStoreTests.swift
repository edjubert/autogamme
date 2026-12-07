import AutoSheetCore
import XCTest
@testable import AutoSheetAppiOS

@MainActor
final class TuningStoreTests: XCTestCase {
    private var root: URL!

    /// Accordage ouvert en ré (D A D G B E), différent du classique.
    private let openD = [38, 45, 50, 55, 59, 64]

    override func setUpWithError() throws {
        root = try TestFixtures.makeTemporaryDirectory()
    }

    override func tearDownWithError() throws {
        TestFixtures.remove(root)
        root = nil
    }

    func testStartsWithStandardOnly() {
        let store = TuningStore(root: root)
        XCTAssertEqual(store.tunings, [Tunings.standard])
        XCTAssertNil(store.errorMessage)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.fileURL.path))
    }

    func testAddWritesFileAndReloads() throws {
        let store = TuningStore(root: root)
        let added = try XCTUnwrap(store.add(name: "  Drop D ", pitches: openD))
        XCTAssertEqual(added.name, "Drop D")
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.fileURL.path))

        let reloaded = TuningStore(root: root)
        XCTAssertEqual(reloaded.tunings.map(\.name), [Tunings.standard.name, "Drop D"])
        XCTAssertEqual(reloaded.tuning(id: added.id).stringPitches, openD)
        XCTAssertNil(reloaded.errorMessage)
    }

    func testUpdateKeepsIdentifierAndPersists() throws {
        let store = TuningStore(root: root)
        let added = try XCTUnwrap(store.add(name: "Drop D", pitches: openD))
        XCTAssertTrue(store.update(id: added.id, name: "Ouvert D", pitches: [38, 45, 50, 55, 59, 62]))

        let reloaded = TuningStore(root: root)
        XCTAssertEqual(reloaded.tuning(id: added.id).name, "Ouvert D")
        XCTAssertEqual(reloaded.tuning(id: added.id).stringPitches, [38, 45, 50, 55, 59, 62])
        XCTAssertEqual(reloaded.tunings.count, 2)
    }

    func testDeleteFallsBackToStandard() throws {
        let store = TuningStore(root: root)
        let added = try XCTUnwrap(store.add(name: "Ouvert D", pitches: openD))
        let scores = [
            score("Ouvert D", tuning: openD),
            score("Classique", tuning: Tunings.standard.stringPitches),
            score("Sans accordage", tuning: nil),
        ]
        XCTAssertEqual(store.titles(using: added, in: scores), ["Ouvert D"])
        XCTAssertEqual(store.titles(using: Tunings.standard, in: scores), ["Classique", "Sans accordage"])

        store.delete(id: added.id)

        XCTAssertEqual(store.tunings, [Tunings.standard])
        XCTAssertEqual(
            store.titles(using: Tunings.standard, in: scores),
            ["Ouvert D", "Classique", "Sans accordage"]
        )
        XCTAssertEqual(TuningStore(root: root).tunings, [Tunings.standard])
    }

    func testUnknownManifestTuningIsAttributedToStandard() throws {
        let store = TuningStore(root: root)
        let added = try XCTUnwrap(store.add(name: "Ouvert D", pitches: openD))
        let scores = [score("Inconnu", tuning: [33, 45, 50, 55, 59, 64])]

        XCTAssertEqual(store.titles(using: added, in: scores), [])
        XCTAssertEqual(store.titles(using: Tunings.standard, in: scores), ["Inconnu"])
    }

    func testStandardCannotBeDeletedOrUpdated() {
        let store = TuningStore(root: root)
        store.delete(id: Tunings.standard.id)
        XCTAssertEqual(store.tunings, [Tunings.standard])

        XCTAssertFalse(store.update(id: Tunings.standard.id, name: "Bricolé", pitches: openD))
        XCTAssertEqual(store.tunings, [Tunings.standard])
        XCTAssertNotNil(store.errorMessage)
    }

    func testInvalidPitchesAreRejected() {
        XCTAssertEqual(TuningPitches.parse(["D2", "A2", "D3", "A3", "D4", "F4"]), [38, 45, 50, 57, 62, 65])
        XCTAssertEqual(TuningPitches.parse(["d2", " a2 ", "D3", "a#3", "D4", "F4"]), [38, 45, 50, 58, 62, 65])
        XCTAssertNil(TuningPitches.parse(["", "A2", "D3", "A3", "D4", "F4"]))
        XCTAssertNil(TuningPitches.parse(["D2", "A2", "D3", "A3", "D4"]))
        XCTAssertNil(TuningPitches.parse(["D2", "A2", "D3", "A3", "D4", "H4"]))
        XCTAssertNil(TuningPitches.parse(["D2", "A2", "D3", "A3", "D4", "F"]))
        XCTAssertEqual(TuningPitches.validationError(["D2", "A2", "D3", "A3", "D4", "H4"]), "Note invalide : « H4 » (format attendu : E2, A#3...)")
        XCTAssertNil(TuningPitches.validationError(TuningPitches.texts(from: openD)))
        XCTAssertEqual(TuningPitches.parse(TuningPitches.texts(from: openD)), openD)
    }

    func testAddRejectsEmptyNameOrWrongPitchCount() {
        let store = TuningStore(root: root)
        XCTAssertNil(store.add(name: "   ", pitches: openD))
        XCTAssertNil(store.add(name: "Cinq cordes", pitches: [38, 45, 50, 55, 59]))
        XCTAssertEqual(store.tunings, [Tunings.standard])
        XCTAssertNotNil(store.errorMessage)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.fileURL.path))
    }

    func testCorruptedFileFallsBackToStandard() throws {
        try TestFixtures.write("{ pas du json", to: root, name: "tunings.json")
        let store = TuningStore(root: root)
        XCTAssertEqual(store.tunings, [Tunings.standard])
        XCTAssertNotNil(store.errorMessage)
    }

    func testMissingOrInvalidEntriesAreRepaired() throws {
        try TestFixtures.write(
            """
            [
              {"id": "mine", "name": "Ouvert D", "stringPitches": [38, 45, 50, 55, 59, 64]},
              {"id": "", "name": "Sans identifiant", "stringPitches": [38, 45, 50, 55, 59, 64]},
              {"id": "mine", "name": "Doublon", "stringPitches": [38, 45, 50, 55, 59, 64]},
              {"id": "casse", "name": "Cassé", "stringPitches": [38, 45]}
            ]
            """,
            to: root,
            name: "tunings.json"
        )
        let store = TuningStore(root: root)
        XCTAssertEqual(store.tunings.map(\.id), [Tunings.standard.id, "mine"])
        XCTAssertEqual(store.tunings.map(\.name), [Tunings.standard.name, "Ouvert D"])
    }

    func testTuningLookupFallsBackToStandard() {
        let store = TuningStore(root: root)
        XCTAssertEqual(store.tuning(id: "inconnu"), Tunings.standard)
    }

    private func score(_ title: String, tuning: [Int]?) -> ImportedScore {
        let manifest = Manifest(
            source: "test",
            title: title,
            createdAt: "2026-01-02T03:04:05+00:00",
            files: ManifestFiles(
                audio: "audio.wav",
                midi: "transcription.mid",
                musicxml: "partition.musicxml",
                tab: "tablature.tab"
            ),
            cellMs: 100,
            noteCount: 12,
            tuning: tuning
        )
        return ImportedScore(
            folderName: title,
            directory: root.appendingPathComponent(title, isDirectory: true),
            manifest: manifest
        )
    }
}

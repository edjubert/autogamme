import AutoSheetCore
import XCTest
@testable import AutoSheetAppiOS

/// Décodage de `tablature.json` et repli quand il manque.
final class TabDocumentLoaderTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = try TestFixtures.makeTemporaryDirectory()
    }

    override func tearDownWithError() throws {
        TestFixtures.remove(directory)
        directory = nil
    }

    private static let documentJSON = """
    {
      "tuning": [40, 45, 50, 55, 59, 64],
      "beatsPerBar": 3,
      "cellMs": 125.0,
      "beats": [0.0, 0.5, 1.0],
      "notes": [
        { "cell": 0, "string": 0, "fret": 0, "harmonic": false },
        { "cell": 4, "string": 1, "fret": 7, "harmonic": true },
        { "cell": 8, "string": 5, "fret": 12 }
      ]
    }
    """

    func testDecodesDocumentFromTheEngine() throws {
        let document = try XCTUnwrap(TabDocumentLoader.decode(Data(Self.documentJSON.utf8)))
        XCTAssertEqual(document.tuning, [40, 45, 50, 55, 59, 64])
        XCTAssertEqual(document.beatsPerBar, 3)
        XCTAssertEqual(document.cellMs, 125)
        XCTAssertEqual(document.beats, [0.0, 0.5, 1.0])
        XCTAssertEqual(document.notes.count, 3)
        XCTAssertEqual(document.notes.map(\.cell), [0, 4, 8])
        XCTAssertEqual(document.notes.map(\.fret), [0, 7, 12])
        XCTAssertEqual(document.notes.map(\.string), [0, 1, 5])
        XCTAssertEqual(document.notes[1].harmonic, true)
        // Le champ absent vaut faux, comme côté moteur.
        XCTAssertEqual(document.notes[2].harmonic ?? false, false)
    }

    func testRejectsInvalidDocuments() {
        XCTAssertNil(TabDocumentLoader.decode(Data("{ pas du json".utf8)))
        XCTAssertNil(TabDocumentLoader.decode(Data("{}".utf8)))
        // Un accordage vide ne donne aucune corde à dessiner.
        let emptyTuning = #"{ "tuning": [], "notes": [] }"#
        XCTAssertNil(TabDocumentLoader.decode(Data(emptyTuning.utf8)))
    }

    func testLoadsFromDisk() throws {
        let url = directory.appendingPathComponent("tablature.json")
        try Data(Self.documentJSON.utf8).write(to: url)
        let document = try XCTUnwrap(TabDocumentLoader.load(from: url))
        XCTAssertEqual(document.notes.count, 3)
        XCTAssertNil(TabDocumentLoader.load(from: directory.appendingPathComponent("absent.json")))
    }

    // MARK: - Repli

    func testScoreWithoutTabJsonFallsBackToPDF() throws {
        let score = try makeScore(
            files: ["tabPdf": "tablature.pdf"],
            writing: ["tablature.pdf": "%PDF-1.4"]
        )
        XCTAssertNil(score.tabDocument)
        XCTAssertNotNil(score.tabPdfURL)
    }

    func testScoreReadsTabJsonAndPartitionPDF() throws {
        let score = try makeScore(
            files: ["tabJson": "tablature.json"],
            writing: ["tablature.json": Self.documentJSON, "partition.pdf": "%PDF-1.4"]
        )
        let document = try XCTUnwrap(score.tabDocument)
        XCTAssertEqual(document.tuning.count, 6)
        XCTAssertNotNil(score.partitionPDFURL)
    }

    func testPartitionPDFIsOptional() throws {
        let score = try makeScore(files: ["svg": "partition.svg"], writing: ["partition.svg": "<svg/>"])
        XCTAssertNil(score.partitionPDFURL)
        XCTAssertNotNil(score.partitionSVGURL)
    }

    private func makeScore(files: [String: String], writing: [String: String]) throws -> ImportedScore {
        var all = TestFixtures.requiredFiles
        for (key, value) in files { all[key] = value }
        let manifest = try JSONDecoder().decode(
            Manifest.self,
            from: TestFixtures.manifestJSON(files: all)
        )
        for name in manifest.files.requiredNames {
            try TestFixtures.write("x", to: directory, name: name)
        }
        for (name, content) in writing {
            try TestFixtures.write(content, to: directory, name: name)
        }
        return ImportedScore(folderName: "morceau", directory: directory, manifest: manifest)
    }
}

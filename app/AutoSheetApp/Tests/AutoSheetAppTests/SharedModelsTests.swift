import AutoSheetCore
import XCTest

/// Garde le contrat JSON entre le CLI Python, l'app macOS et les modèles
/// partagés de `AutoSheetCore`.
final class SharedModelsTests: XCTestCase {
    /// Manifeste tel que l'écrit le CLI : il contient aussi `beatsPerBar` et
    /// `harmonicCount`, que les modèles Swift ignorent.
    private let manifestJSON = """
    {
      "source": "https://www.youtube.com/watch?v=exemple",
      "title": "Koyunbaba",
      "createdAt": "2026-01-15T10:42:00+00:00",
      "files": {
        "audio": "audio.wav",
        "midi": "transcription.mid",
        "playback": "lecture.mid",
        "musicxml": "partition.musicxml",
        "tab": "tablature.tab",
        "svg": "partition.svg",
        "tabPdf": "tablature.pdf",
        "tabJson": "tablature.json"
      },
      "cellMs": 125.0,
      "noteCount": 512,
      "bpm": 120.0,
      "tuning": [40, 45, 50, 55, 59, 64],
      "beats": [0.0, 0.5, 1.0],
      "beatsPerBar": 4,
      "harmonicCount": 3
    }
    """

    func testManifestDecodesTheCLIOutputShape() throws {
        let data = Data(manifestJSON.utf8)
        let manifest = try JSONDecoder().decode(Manifest.self, from: data)
        XCTAssertEqual(manifest.title, "Koyunbaba")
        XCTAssertEqual(manifest.files.tabJson, "tablature.json")
        XCTAssertEqual(manifest.files.requiredNames, ["audio.wav", "transcription.mid", "partition.musicxml", "tablature.tab"])
        XCTAssertEqual(manifest.files.names.count, 8)
        XCTAssertEqual(manifest.tuning, [40, 45, 50, 55, 59, 64])
        XCTAssertEqual(manifest.cellMs, 125)
        XCTAssertEqual(manifest.beats, [0.0, 0.5, 1.0])

        let reencoded = try JSONEncoder().encode(manifest)
        XCTAssertEqual(try JSONDecoder().decode(Manifest.self, from: reencoded), manifest)
    }

    func testHistoryEntriesRoundTripWithTheAppDateStrategies() throws {
        let manifest = try JSONDecoder().decode(Manifest.self, from: Data(manifestJSON.utf8))
        let generation = Generation(
            id: UUID(uuidString: "8C6F1F8E-2A2B-4B4C-9E0D-9C0B6A5E4F31")!,
            dirName: "8C6F1F8E-2A2B-4B4C-9E0D-9C0B6A5E4F31",
            manifest: manifest,
            tuningId: Tunings.standard.id,
            favorite: true,
            createdAt: Date(timeIntervalSince1970: 1_768_471_320)
        )

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode([generation])

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode([Generation].self, from: data)
        XCTAssertEqual(decoded.count, 1)
        XCTAssertEqual(decoded[0].id, generation.id)
        XCTAssertEqual(decoded[0].createdAt, generation.createdAt)
        XCTAssertEqual(decoded[0].manifest, manifest)

        // Repli de l'app pour les historiques à dates numériques.
        let legacy = try JSONEncoder().encode([generation])
        XCTAssertEqual(try JSONDecoder().decode([Generation].self, from: legacy)[0].createdAt, generation.createdAt)
    }

    func testStandardTuningAndNoteNames() {
        XCTAssertEqual(Tunings.standard.stringPitches.count, 6)
        XCTAssertEqual(NoteName.name(from: 64), "E4")
        XCTAssertEqual(NoteName.midi(from: "E4"), 64)
        XCTAssertNil(NoteName.midi(from: "H2"))
    }
}

import AppKit
import XCTest
@testable import AutoSheetApp

/// Export Guitar Pro 5 : nom de fichier proposé, arguments passés au CLI et
/// sortie du panneau d'enregistrement.
final class GuitarProExportTests: XCTestCase {
    // MARK: - Nom de fichier

    func testDefaultFileNameKeepsAPlainTitle() {
        XCTAssertEqual(GuitarProExport.defaultFileName(for: "Koyunbaba"), "Koyunbaba.gp5")
        XCTAssertEqual(GuitarProExport.defaultFileName(for: "Prélude n°3"), "Prélude n°3.gp5")
    }

    func testDefaultFileNameReplacesForbiddenCharacters() {
        XCTAssertEqual(GuitarProExport.defaultFileName(for: "Sonate / mi:mineur"), "Sonate - mi-mineur.gp5")
        XCTAssertEqual(GuitarProExport.defaultFileName(for: "a\\b?c%d*e|f\"g<h>i"), "a-b-c-d-e-f-g-h-i.gp5")
        XCTAssertEqual(GuitarProExport.defaultFileName(for: "ligne\nsuivante"), "ligne-suivante.gp5")
    }

    func testDefaultFileNameTrimsEdgesAndFallsBack() {
        XCTAssertEqual(GuitarProExport.defaultFileName(for: "  .Asturias.  "), "Asturias.gp5")
        XCTAssertEqual(GuitarProExport.defaultFileName(for: "Koyunbaba/"), "Koyunbaba.gp5")
        XCTAssertEqual(GuitarProExport.defaultFileName(for: ""), "generation.gp5")
        XCTAssertEqual(GuitarProExport.defaultFileName(for: "///"), "generation.gp5")
    }

    func testDefaultFileNameIsBounded() {
        let name = GuitarProExport.defaultFileName(for: String(repeating: "Koyunbaba ", count: 40))
        XCTAssertLessThanOrEqual(name.count, ShareBundle.maxBaseLength + ".gp5".count)
        XCTAssertTrue(name.hasSuffix(".gp5"))
        XCTAssertFalse(name.hasPrefix("-"))
    }

    // MARK: - Arguments

    func testArgumentsFollowTheContract() {
        let arguments = GuitarProExport.arguments(
            generationDirectory: URL(fileURLWithPath: "/tmp/generations/koyunbaba", isDirectory: true),
            destination: URL(fileURLWithPath: "/Users/moi/Musique/Koyunbaba.gp5")
        )
        XCTAssertEqual(arguments, [
            "--export-gp", "/tmp/generations/koyunbaba",
            "--gp-out", "/Users/moi/Musique/Koyunbaba.gp5",
        ])
    }

    // MARK: - Panneau d'enregistrement

    func testCancelledPanelProducesNoDestination() {
        let url = URL(fileURLWithPath: "/Users/moi/Musique/Koyunbaba.gp5")
        XCTAssertNil(GuitarProExport.destination(for: .cancel, url: url))
        XCTAssertNil(GuitarProExport.destination(for: .cancel, url: nil))
        // Une validation sans URL ne produit rien non plus.
        XCTAssertNil(GuitarProExport.destination(for: .OK, url: nil))
    }

    func testValidatedPanelKeepsOrCompletesTheExtension() {
        let chosen = URL(fileURLWithPath: "/Users/moi/Musique/Koyunbaba.gp5")
        XCTAssertEqual(GuitarProExport.destination(for: .OK, url: chosen), chosen)

        // Extension omise ou remplacée : le fichier reste un .gp5.
        let withoutExtension = URL(fileURLWithPath: "/Users/moi/Musique/Koyunbaba")
        XCTAssertEqual(
            GuitarProExport.destination(for: .OK, url: withoutExtension)?.lastPathComponent,
            "Koyunbaba.gp5"
        )
        let wrongExtension = URL(fileURLWithPath: "/Users/moi/Musique/Koyunbaba.txt")
        XCTAssertEqual(
            GuitarProExport.destination(for: .OK, url: wrongExtension)?.lastPathComponent,
            "Koyunbaba.gp5"
        )
        let upperCased = URL(fileURLWithPath: "/Users/moi/Musique/Koyunbaba.GP5")
        XCTAssertEqual(GuitarProExport.destination(for: .OK, url: upperCased), upperCased)
    }

    // MARK: - Appel du CLI

    func testExportWritesTheFileThroughTheEngine() async throws {
        let generation = try makeGenerationDirectory()
        let destination = try makeTemporaryRoot().appendingPathComponent("Koyunbaba.gp5")
        let engine = try makeFakeEngine(
            body: """
            while [ $# -gt 0 ]; do
                if [ "$1" = "--gp-out" ]; then
                    shift
                    printf 'GP5-fichier' > "$1"
                    exit 0
                fi
                shift
            done
            exit 1
            """
        )

        let written = try await GuitarProExport.create(
            enginePath: engine.url.path,
            generationDirectory: generation,
            destination: destination
        )

        XCTAssertEqual(written, destination)
        XCTAssertEqual(try String(contentsOf: destination, encoding: .utf8), "GP5-fichier")

        // Les arguments partent dans l'ordre attendu par le CLI.
        let arguments = try String(contentsOf: engine.log, encoding: .utf8)
            .split(whereSeparator: \.isNewline)
            .map(String.init)
        XCTAssertEqual(arguments, ["--export-gp", generation.path, "--gp-out", destination.path])
    }

    func testFailingEngineReportsItsOutput() async throws {
        let generation = try makeGenerationDirectory()
        let destination = try makeTemporaryRoot().appendingPathComponent("Koyunbaba.gp5")
        let engine = try makeFakeEngine(body: "echo 'tablature.json introuvable' >&2; exit 2")

        do {
            _ = try await GuitarProExport.create(
                enginePath: engine.url.path,
                generationDirectory: generation,
                destination: destination
            )
            XCTFail("Un moteur en échec doit être signalé.")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("tablature.json introuvable"), error.localizedDescription)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
    }

    // MARK: - Outils

    private func makeTemporaryRoot() throws -> URL {
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("AutoSheetTests-\\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: root)
        }
        return root
    }

    private func makeGenerationDirectory() throws -> URL {
        let directory = try makeTemporaryRoot().appendingPathComponent("generation", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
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
        return directory
    }

    /// Faux CLI : journalise ses arguments puis exécute `body`.
    private func makeFakeEngine(body: String) throws -> (url: URL, log: URL) {
        let folder = try makeTemporaryRoot()
        let log = folder.appendingPathComponent("args.txt")
        let url = folder.appendingPathComponent("faux-cli")
        let script = """
        #!/bin/sh
        printf '%s\\n' "$@" > "\(log.path)"
        \(body)
        """
        try script.write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return (url, log)
    }
}

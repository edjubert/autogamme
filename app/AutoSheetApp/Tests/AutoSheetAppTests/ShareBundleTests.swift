import XCTest
@testable import AutoSheetApp

/// Archive `.autosheet` du partage natif : nom de fichier, dossier temporaire
/// et appel du CLI.
final class ShareBundleTests: XCTestCase {
    // MARK: - Nom de fichier

    func testFileNameKeepsAPlainTitle() {
        XCTAssertEqual(ShareBundle.fileName(for: "Koyunbaba"), "Koyunbaba.autosheet")
        XCTAssertEqual(ShareBundle.fileName(for: "Prélude n°3"), "Prélude n°3.autosheet")
    }

    func testFileNameReplacesForbiddenCharacters() {
        XCTAssertEqual(ShareBundle.fileName(for: "Sonate / mi:mineur"), "Sonate - mi-mineur.autosheet")
        XCTAssertEqual(ShareBundle.fileName(for: "a\\b?c%d*e|f\"g<h>i"), "a-b-c-d-e-f-g-h-i.autosheet")
        XCTAssertEqual(ShareBundle.fileName(for: "ligne\nsuivante"), "ligne-suivante.autosheet")
    }

    func testFileNameTrimsDotsAndSpacesOnEdges() {
        XCTAssertEqual(ShareBundle.fileName(for: "  .Asturias.  "), "Asturias.autosheet")
        XCTAssertEqual(ShareBundle.fileName(for: "Koyunbaba/"), "Koyunbaba.autosheet")
    }

    func testFileNameFallsBackWhenNothingUsableRemains() {
        XCTAssertEqual(ShareBundle.fileName(for: ""), "generation.autosheet")
        XCTAssertEqual(ShareBundle.fileName(for: "   "), "generation.autosheet")
        XCTAssertEqual(ShareBundle.fileName(for: "///"), "generation.autosheet")
        XCTAssertEqual(ShareBundle.fileName(for: "..."), "generation.autosheet")
    }

    func testFileNameIsBoundedInLength() {
        let name = ShareBundle.fileName(for: String(repeating: "Koyunbaba ", count: 40))
        XCTAssertLessThanOrEqual(name.count, ShareBundle.maxBaseLength + ".autosheet".count)
        XCTAssertTrue(name.hasSuffix(".autosheet"))
        XCTAssertFalse(name.hasPrefix("-"))
    }

    // MARK: - Dossier temporaire

    func testTemporaryFileIsUniqueAndCleanedUp() throws {
        let root = try makeTemporaryRoot()
        let first = try ShareBundle.temporaryFile(for: "Koyunbaba", in: root)
        let second = try ShareBundle.temporaryFile(for: "Koyunbaba", in: root)

        XCTAssertNotEqual(first, second)
        XCTAssertNotEqual(first.deletingLastPathComponent(), second.deletingLastPathComponent())
        XCTAssertEqual(first.lastPathComponent, "Koyunbaba.autosheet")
        XCTAssertTrue(first.deletingLastPathComponent().lastPathComponent.hasPrefix("AutoSheet-Partage-"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: first.deletingLastPathComponent().path))

        ShareBundle.remove(first)
        XCTAssertFalse(FileManager.default.fileExists(atPath: first.deletingLastPathComponent().path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: second.deletingLastPathComponent().path))
    }

    // MARK: - Appel du CLI

    func testArchiveIsCreatedByTheEngine() async throws {
        let root = try makeTemporaryRoot()
        let generation = try makeGenerationDirectory()
        let engine = try makeFakeEngine(
            body: """
            while [ $# -gt 0 ]; do
                if [ "$1" = "--bundle-out" ]; then
                    shift
                    printf 'PK-archive' > "$1"
                    exit 0
                fi
                shift
            done
            exit 1
            """
        )

        let archive = try await ShareBundle.create(
            enginePath: engine.url.path,
            generationDirectory: generation,
            title: "Koyunbaba",
            in: root
        )
        defer { ShareBundle.remove(archive) }

        XCTAssertEqual(archive.lastPathComponent, "Koyunbaba.autosheet")
        XCTAssertEqual(try String(contentsOf: archive, encoding: .utf8), "PK-archive")

        // Les arguments partent dans l'ordre attendu par le CLI.
        let arguments = try String(contentsOf: engine.log, encoding: .utf8)
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map(String.init)
        XCTAssertEqual(Array(arguments.prefix(4)), ["--bundle", generation.path, "--bundle-out", archive.path])
    }

    func testSilentEngineFailsWithoutLeavingFiles() async throws {
        let root = try makeTemporaryRoot()
        let generation = try makeGenerationDirectory()
        let engine = try makeFakeEngine(body: "exit 0")

        do {
            _ = try await ShareBundle.create(
                enginePath: engine.url.path,
                generationDirectory: generation,
                title: "Koyunbaba",
                in: root
            )
            XCTFail("Un moteur qui n’écrit rien doit être signalé.")
        } catch let error as EngineError {
            guard case .archiveMissing = error else {
                return XCTFail("Erreur inattendue : \(error)")
            }
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), [])
    }

    func testFailingEngineReportsItsOutputAndCleansUp() async throws {
        let root = try makeTemporaryRoot()
        let generation = try makeGenerationDirectory()
        let engine = try makeFakeEngine(body: "echo 'manifeste introuvable' >&2; exit 3")

        do {
            _ = try await ShareBundle.create(
                enginePath: engine.url.path,
                generationDirectory: generation,
                title: "Koyunbaba",
                in: root
            )
            XCTFail("Un moteur en échec doit être signalé.")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("manifeste introuvable"), error.localizedDescription)
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), [])
    }

    // MARK: - Outils

    private func makeTemporaryRoot() throws -> URL {
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("AutoSheetTests-\(UUID().uuidString)", isDirectory: true)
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

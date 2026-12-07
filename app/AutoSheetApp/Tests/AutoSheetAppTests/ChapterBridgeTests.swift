import Foundation
import XCTest
@testable import AutoSheetApp

/// Contrat entre l'app et `auto-sheet-cli --chapters --thumbnails` : arguments
/// passés, chemin des vignettes et dossier de cache par URL.
final class ChapterBridgeTests: XCTestCase {
    func testChaptersPassesTheThumbnailsDirectory() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("chapitres-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let argsFile = dir.appendingPathComponent("args.txt")
        let stub = dir.appendingPathComponent("auto-sheet-cli")
        let thumbnail = dir.appendingPathComponent("1.jpg").path
        let script = """
        #!/bin/sh
        printf '%s\\n' "$@" > "\(argsFile.path)"
        echo '[{"index":1,"title":"Introduction","start":0,"end":61,"thumbnail":"\(thumbnail)"}]'
        """
        try script.write(to: stub, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: stub.path)

        let thumbnailsDir = dir.appendingPathComponent("thumbnails", isDirectory: true)
        let chapters = await EngineBridge.chapters(
            enginePath: stub.path, url: "https://youtu.be/x", thumbnailsDir: thumbnailsDir
        )

        XCTAssertEqual(chapters.count, 1)
        XCTAssertEqual(chapters[0].title, "Introduction")
        XCTAssertEqual(chapters[0].thumbnail, thumbnail)

        let arguments = try String(contentsOf: argsFile, encoding: .utf8)
            .split(whereSeparator: \.isNewline)
            .map(String.init)
        XCTAssertEqual(arguments, ["--chapters", "https://youtu.be/x", "--thumbnails", thumbnailsDir.path])
    }

    func testChapterDecodesTheThumbnailPath() throws {
        let json = """
        [{"index": 1, "title": "Introduction", "start": 0, "end": 260.5,
          "thumbnail": "/Users/moi/Library/thumbnails/1.jpg"}]
        """
        let chapters = try JSONDecoder().decode([Chapter].self, from: Data(json.utf8))
        XCTAssertEqual(chapters[0].thumbnail, "/Users/moi/Library/thumbnails/1.jpg")
        XCTAssertEqual(chapters[0].durationLabel, "04:20")

        // Sans `--thumbnails`, le JSON d'origine reste lisible.
        let plain = """
        [{"index": 1, "title": "Introduction", "start": 0, "end": 260.5}]
        """
        let withoutThumbnails = try JSONDecoder().decode([Chapter].self, from: Data(plain.utf8))
        XCTAssertNil(withoutThumbnails[0].thumbnail)
    }

    func testThumbnailCacheDirectoryIsStablePerURL() {
        let root = URL(fileURLWithPath: "/tmp/auto_sheet", isDirectory: true)
        let url = "https://www.youtube.com/watch?v=exemple"
        let first = EngineBridge.thumbnailsDirectory(for: url, root: root)
        let second = EngineBridge.thumbnailsDirectory(for: url, root: root)

        XCTAssertEqual(first, second)
        XCTAssertEqual(first.deletingLastPathComponent().lastPathComponent, "thumbnails")
        XCTAssertEqual(first.lastPathComponent.count, 16)
        XCTAssertNotEqual(
            first, EngineBridge.thumbnailsDirectory(for: "https://youtu.be/autre", root: root)
        )
    }
}

import Foundation

enum TestFixtures {
    static let token = "3F2504E0-4F89-11D3-9A0C-0305E82C3301"

    static let requiredFiles: [String: String] = [
        "audio": "audio.wav",
        "midi": "transcription.mid",
        "musicxml": "partition.musicxml",
        "tab": "tablature.tab",
    ]

    /// Manifeste au format du CLI Python.
    static func manifestJSON(
        title: String = "Essai",
        files: [String: String] = requiredFiles,
        cellMs: Double = 100,
        noteCount: Int = 12,
        createdAt: String = "2026-01-02T03:04:05+00:00"
    ) throws -> Data {
        let payload: [String: Any] = [
            "source": "test",
            "title": title,
            "createdAt": createdAt,
            "files": files,
            "cellMs": cellMs,
            "noteCount": noteCount,
        ]
        return try JSONSerialization.data(withJSONObject: payload)
    }

    /// Dossier temporaire propre à chaque test.
    static func makeTemporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("AutoSheetTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func remove(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
    }

    static func write(_ text: String, to directory: URL, name: String) throws {
        try Data(text.utf8).write(to: directory.appendingPathComponent(name))
    }
}

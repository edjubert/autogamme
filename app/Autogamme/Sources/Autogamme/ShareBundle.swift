import Foundation

enum ShareBundle {
    static let fileExtension = "autogamme"
    static let maxBaseLength = 60
    static let fallbackBase = "generation"

    static func fileName(for title: String) -> String {
        "\(sanitizedBase(title)).\(fileExtension)"
    }

    static func sanitizedBase(_ title: String) -> String {
        let forbidden = CharacterSet(charactersIn: "/\\:?%*|\"<>")
            .union(.controlCharacters)
            .union(.illegalCharacters)

        var base = ""
        for scalar in title.unicodeScalars {
            base.append(forbidden.contains(scalar) ? "-" : Character(scalar))
        }
        base = trimEdges(base)
        if base.count > maxBaseLength {
            base = trimEdges(String(base.prefix(maxBaseLength)))
        }
        guard base.contains(where: { $0.isLetter || $0.isNumber }) else {
            return fallbackBase
        }
        return base
    }

    private static func trimEdges(_ text: String) -> String {
        text.trimmingCharacters(in: CharacterSet(charactersIn: " .-"))
    }

    static func temporaryFile(
        for title: String,
        in root: URL = FileManager.default.temporaryDirectory
    ) throws -> URL {
        let folder = root.appendingPathComponent("Autogamme-Partage-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent(fileName(for: title))
    }

    static func remove(_ url: URL) {
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
    }

    static func create(
        enginePath: String,
        generationDirectory: URL,
        title: String,
        in root: URL = FileManager.default.temporaryDirectory
    ) async throws -> URL {
        let url = try temporaryFile(for: title, in: root)
        do {
            try await EngineBridge.bundle(enginePath: enginePath, directory: generationDirectory, out: url)
        } catch {
            remove(url)
            throw error
        }
        guard FileManager.default.fileExists(atPath: url.path) else {
            remove(url)
            throw EngineError.archiveMissing
        }
        return url
    }
}

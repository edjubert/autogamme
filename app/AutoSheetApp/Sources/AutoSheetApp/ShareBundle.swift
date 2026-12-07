import Foundation

/// Archive `.autosheet` d'une génération, préparée pour le partage natif
/// (AirDrop, Messages, Mail).
enum ShareBundle {
    /// Extension du fichier produit par `auto-sheet-cli --bundle`.
    static let fileExtension = "autosheet"
    /// Longueur maximale du titre conservé, extension non comprise.
    static let maxBaseLength = 60
    /// Repli quand le titre ne laisse aucun caractère utilisable.
    static let fallbackBase = "generation"

    /// Nom de fichier sûr tiré du titre d'une génération.
    static func fileName(for title: String) -> String {
        "\(sanitizedBase(title)).\(fileExtension)"
    }

    /// Titre réduit à ce qu'un nom de fichier accepte : séparateurs et
    /// caractères réservés remplacés, bords nettoyés, longueur bornée.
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

    /// Fichier temporaire d'un partage : un dossier par partage, donc aucun
    /// risque de collision entre deux exports du même titre.
    static func temporaryFile(
        for title: String,
        in root: URL = FileManager.default.temporaryDirectory
    ) throws -> URL {
        let folder = root.appendingPathComponent("AutoSheet-Partage-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent(fileName(for: title))
    }

    /// Supprime le dossier temporaire qui porte l'archive.
    static func remove(_ url: URL) {
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
    }

    /// Crée l'archive via le CLI et renvoie son URL temporaire. En cas d'échec,
    /// le dossier temporaire est retiré : rien ne reste sur le disque.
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
        // Un moteur qui ignore l'option sortirait sans rien écrire.
        guard FileManager.default.fileExists(atPath: url.path) else {
            remove(url)
            throw EngineError.archiveMissing
        }
        return url
    }
}

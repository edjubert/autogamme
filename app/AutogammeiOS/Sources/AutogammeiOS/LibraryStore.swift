import AutogammeCore
import Foundation

/// Bibliothèque locale : un dossier par morceau sous `Documents/Autogamme/`.
@MainActor
final class LibraryStore: ObservableObject {
    @Published private(set) var scores: [ImportedScore] = []
    @Published private(set) var errorMessage: String?

    /// Racine des morceaux importés, créée au premier accès.
    nonisolated static var root: URL {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return rootDirectory(in: documents)
    }

    /// Calcule la racine sous `documents`. Reprend l'ancien dossier `AutoSheet`
    /// s'il existe et que le nouveau n'a pas été créé.
    nonisolated static func rootDirectory(
        in documents: URL,
        fileManager: FileManager = .default
    ) -> URL {
        let root = documents.appendingPathComponent("Autogamme", isDirectory: true)
        let legacy = documents.appendingPathComponent("AutoSheet", isDirectory: true)
        if !fileManager.fileExists(atPath: root.path),
           fileManager.fileExists(atPath: legacy.path) {
            try? fileManager.moveItem(at: legacy, to: root)
        }
        return root
    }

    let root: URL

    init(root: URL = LibraryStore.root) {
        self.root = root
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        reload()
    }

    func reload() {
        let fileManager = FileManager.default
        let folderURLs: [URL]
        do {
            folderURLs = try fileManager.contentsOfDirectory(
                at: root,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            )
        } catch {
            scores = []
            errorMessage = "Impossible de lire la bibliothèque. \(error.localizedDescription)"
            return
        }

        var loaded: [ImportedScore] = []
        var skipped = 0
        for folder in folderURLs {
            guard (try? folder.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true else {
                continue
            }
            if let score = Self.load(folder: folder) {
                loaded.append(score)
            } else {
                skipped += 1
            }
        }
        loaded.sort { lhs, rhs in
            let left = lhs.createdAt ?? .distantPast
            let right = rhs.createdAt ?? .distantPast
            return left > right
        }
        scores = loaded
        errorMessage = skipped > 0
            ? "\(skipped) dossier(s) sans manifeste lisible ignoré(s)."
            : nil
    }

    private static func load(folder: URL) -> ImportedScore? {
        let manifestURL = folder.appendingPathComponent("manifest.json")
        guard let data = try? Data(contentsOf: manifestURL),
              let manifest = try? JSONDecoder().decode(Manifest.self, from: data),
              ImportedScore.validate(manifest) else {
            return nil
        }
        return ImportedScore(
            folderName: folder.lastPathComponent,
            directory: folder,
            manifest: manifest
        )
    }
}

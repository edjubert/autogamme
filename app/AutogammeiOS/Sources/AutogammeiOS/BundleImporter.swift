import AutogammeCore
import Foundation
import UniformTypeIdentifiers
import ZIPFoundation

/// Type de fichier de l'archive d'une génération, produit par
/// `autogamme --bundle` et déclaré dans Info.plist.
enum ScoreBundleArchive {
    static let typeIdentifier = "com.autogamme.bundle"
    static let fileExtension = "autogamme"
    /// Ancienne extension, encore acceptée pour les archives déjà partagées.
    static let legacyFileExtension = "autosheet"
    static let manifestName = "manifest.json"

    /// Type déclaré par l'app, avec repli dynamique si le système ne l'a pas
    /// encore enregistré.
    static var contentType: UTType {
        UTType(filenameExtension: fileExtension)
            ?? UTType(exportedAs: typeIdentifier, conformingTo: .data)
    }
}

enum BundleImportError: LocalizedError, Equatable {
    case unreadableArchive
    case emptyArchive
    case unsafeEntry(String)
    case missingManifest
    case invalidManifest(String)
    case missingFile(String)
    case emptyFile(String)

    var errorDescription: String? {
        switch self {
        case .unreadableArchive:
            return "Archive illisible. Ce fichier n'est pas une archive .autogamme valide."
        case .emptyArchive:
            return "L'archive ne contient aucun fichier."
        case .unsafeEntry(let name):
            return "Chemin refusé dans l'archive : « \(name) »."
        case .missingManifest:
            return "Manifeste absent de l'archive."
        case .invalidManifest(let reason):
            return "Manifeste invalide. \(reason)"
        case .missingFile(let name):
            return "Fichier annoncé absent de l'archive : \(name)."
        case .emptyFile(let name):
            return "Fichier vide dans l'archive : \(name)."
        }
    }
}

/// Installe une archive `.autogamme` dans `Documents/Autogamme/<id>` : entrées
/// validées une par une, décompression dans un dossier de transit, puis
/// déplacement atomique. Un échec ne laisse rien derrière lui.
struct BundleImporter: Sendable {
    let root: URL

    init(root: URL = LibraryStore.root) {
        self.root = root
    }

    func install(from archiveURL: URL) throws -> ImportedScore {
        let fileManager = FileManager.default
        let archive: Archive
        do {
            archive = try Archive(url: archiveURL, accessMode: .read)
        } catch {
            throw BundleImportError.unreadableArchive
        }

        let workspace = fileManager.temporaryDirectory
            .appendingPathComponent("Autogamme-Archive-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: workspace, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: workspace) }

        var names = Set<String>()
        for entry in archive {
            guard Self.isSafeEntryName(entry.path), entry.type == .file else {
                throw BundleImportError.unsafeEntry(entry.path)
            }
            _ = try archive.extract(entry, to: workspace.appendingPathComponent(entry.path))
            names.insert(entry.path)
        }
        guard !names.isEmpty else { throw BundleImportError.emptyArchive }
        guard names.contains(ScoreBundleArchive.manifestName) else {
            throw BundleImportError.missingManifest
        }

        let manifest: Manifest
        do {
            let data = try Data(
                contentsOf: workspace.appendingPathComponent(ScoreBundleArchive.manifestName)
            )
            manifest = try JSONDecoder().decode(Manifest.self, from: data)
        } catch {
            throw BundleImportError.invalidManifest(error.localizedDescription)
        }
        guard ImportedScore.validate(manifest) else {
            throw BundleImportError.invalidManifest("Noms de fichiers ou valeurs hors limites.")
        }
        for name in manifest.files.names {
            guard names.contains(name) else { throw BundleImportError.missingFile(name) }
            let size = (try? workspace.appendingPathComponent(name)
                .resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
            guard size > 0 else { throw BundleImportError.emptyFile(name) }
        }

        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        let destination = ScoreFolder.reserve(in: root, title: manifest.title)
        try fileManager.moveItem(at: workspace, to: destination)
        return ImportedScore(
            folderName: destination.lastPathComponent,
            directory: destination,
            manifest: manifest
        )
    }

    /// Une entrée valide reste à la racine de l'archive : pas de séparateur,
    /// pas de remontée, pas de fichier caché.
    static func isSafeEntryName(_ name: String) -> Bool {
        !name.isEmpty
            && name != "." && name != ".."
            && !name.hasPrefix(".")
            && !name.contains("/") && !name.contains("\\") && !name.contains("\0")
    }
}

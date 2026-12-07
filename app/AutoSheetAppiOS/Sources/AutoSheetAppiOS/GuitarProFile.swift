import Foundation
import UniformTypeIdentifiers

/// Formats Guitar Pro que le visualiseur sait afficher (alphaTab lit GP3/4/5,
/// GPX et GP7). Les identifiants sont déclarés dans `Info.plist` en
/// `UTImportedTypeDeclarations` et `CFBundleDocumentTypes` pour que Fichiers,
/// AirDrop et le sélecteur de documents ouvrent l'app.
enum GuitarProFormat {
    static let extensions = ["gp3", "gp4", "gp5", "gpx", "gp7"]

    static func identifier(_ ext: String) -> String { "com.autosheet.guitar-pro.\(ext)" }

    /// Types proposés au sélecteur, avec `public.data` en repli quand
    /// LaunchServices ne connaît pas les identifiants déclarés.
    static var importables: [UTType] {
        extensions.compactMap { UTType(importedAs: identifier($0), conformingTo: .data) } + [.data]
    }

    static func supports(_ url: URL) -> Bool {
        extensions.contains(url.pathExtension.lowercased())
    }

    /// Liste lisible dans les messages d'erreur : « .gp3, .gp4, … ».
    static var acceptedExtensions: String {
        extensions.map { "." + $0 }.joined(separator: ", ")
    }
}

/// Fichier ouvert par le visualiseur. Le contenu est lu une fois à l'ouverture :
/// plus aucune dépendance au droit d'accès du sélecteur de fichiers, ni à la
/// durée de vie de l'autorisation système accordée pour un AirDrop.
struct GuitarProFile: Identifiable {
    let id = UUID()
    let url: URL
    let data: Data
}

enum GuitarProFileError: LocalizedError, Equatable {
    case unsupportedFormat(String)
    case emptyFile(String)
    case unreadable(name: String, reason: String)

    var errorDescription: String? {
        switch self {
        case .unsupportedFormat(let ext):
            let format = ext.isEmpty ? "inconnu" : ".\(ext)"
            return "Format non pris en charge : \(format). Formats acceptés : \(GuitarProFormat.acceptedExtensions)."
        case .emptyFile(let name):
            return "Le fichier « \(name) » est vide."
        case .unreadable(let name, let reason):
            return "Le fichier « \(name) » n'a pas pu être lu : \(reason)"
        }
    }
}

/// Ouverture d'un fichier Guitar Pro, sans interface : utilisé par le sélecteur
/// de documents, par `onOpenURL` (Fichiers, AirDrop, Mail) et par les tests.
struct GuitarProFileReader {
    func read(_ url: URL) throws -> GuitarProFile {
        guard GuitarProFormat.supports(url) else {
            throw GuitarProFileError.unsupportedFormat(url.pathExtension.lowercased())
        }
        // Un fichier reçu d'une autre app arrive avec une autorisation
        // temporaire : sans elle, la lecture échoue.
        let scoped = url.startAccessingSecurityScopedResource()
        defer {
            if scoped { url.stopAccessingSecurityScopedResource() }
        }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw GuitarProFileError.unreadable(
                name: url.lastPathComponent,
                reason: error.localizedDescription
            )
        }
        guard !data.isEmpty else {
            throw GuitarProFileError.emptyFile(url.lastPathComponent)
        }
        return GuitarProFile(url: url, data: data)
    }
}

/// État de l'ouverture, partagé entre l'onglet Importer, la bibliothèque et la
/// feuille de visualisation.
@MainActor
final class GuitarProOpener: ObservableObject {
    /// Fichier à afficher : non nul, la feuille s'ouvre.
    @Published var file: GuitarProFile?
    /// Dernier refus, effacé par la fermeture de l'alerte.
    @Published var error: String?

    private let reader: GuitarProFileReader
    /// `onOpenURL` et `application(_:open:)` livrent la même URL : on garde de
    /// quoi reconnaître le doublon.
    private var lastSubmission: (url: URL, date: Date)?

    init(reader: GuitarProFileReader = GuitarProFileReader()) {
        self.reader = reader
    }

    func open(_ url: URL) {
        if let lastSubmission,
           lastSubmission.url == url,
           Date().timeIntervalSince(lastSubmission.date) < 3 {
            return
        }
        lastSubmission = (url, Date())
        do {
            error = nil
            file = try reader.read(url)
        } catch {
            file = nil
            self.error = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    func pick(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            open(url)
        case .failure(let error):
            self.error = error.localizedDescription
        }
    }
}

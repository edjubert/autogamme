import AutoSheetCore
import Foundation

/// Morceau importé depuis l'app macOS, stocké dans
/// `Documents/AutoSheet/<dossier>/` avec son `manifest.json`.
struct ImportedScore: Identifiable {
    let folderName: String
    let directory: URL
    let manifest: Manifest

    var id: String { folderName }

    var displayTitle: String {
        let title = manifest.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty ? folderName : title
    }

    var createdAt: Date? {
        ManifestDate.parse(manifest.createdAt)
    }

    var tabPdfURL: URL? { fileURL(manifest.files.tabPdf) }
    var partitionSVGURL: URL? { fileURL(manifest.files.svg) }
    var audioURL: URL? { fileURL(manifest.files.audio) }
    var playbackURL: URL? { fileURL(manifest.files.playback ?? manifest.files.midi) }

    func fileURL(_ name: String?) -> URL? {
        guard let name, Self.isFileName(name) else { return nil }
        let url = directory.appendingPathComponent(name)
        guard FileManager.default.isReadableFile(atPath: url.path) else { return nil }
        return url
    }

    /// Un nom de fichier valide reste dans le dossier du morceau : pas de
    /// séparateur, pas de remontée de chemin.
    static func isFileName(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".."
            && !name.contains("/") && !name.contains("\\") && !name.contains("\0")
    }

    /// Manifeste complet et cohérent avec ce que le CLI Python écrit.
    static func validate(_ manifest: Manifest) -> Bool {
        manifest.files.names.allSatisfy(isFileName)
            && manifest.cellMs.isFinite && manifest.cellMs > 0
            && manifest.noteCount >= 0
    }
}

/// `Manifest` n'est pas `Hashable` : l'identité d'un morceau reste son dossier.
extension ImportedScore: Hashable {
    static func == (lhs: ImportedScore, rhs: ImportedScore) -> Bool {
        lhs.folderName == rhs.folderName && lhs.manifest == rhs.manifest
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(folderName)
    }
}

enum ManifestDate {
    private static let candidateFormatters: [ISO8601DateFormatter] = {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return [fractional, plain]
    }()

    static func parse(_ raw: String) -> Date? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for formatter in candidateFormatters {
            if let date = formatter.date(from: text) { return date }
        }
        return nil
    }
}

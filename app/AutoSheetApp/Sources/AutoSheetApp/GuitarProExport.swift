import AppKit
import Combine
import Foundation
import UniformTypeIdentifiers

/// Contrat avec `auto-sheet-cli --export-gp <DIR> --gp-out <fichier.gp5>` :
/// nom de fichier proposé, arguments et sortie du panneau d'enregistrement.
enum GuitarProExport {
    /// Extension écrite par le CLI.
    static let fileExtension = "gp5"

    /// Type du fichier proposé au panneau, déclaré dans `Info.plist` en
    /// `UTImportedTypeDeclarations`.
    static var contentType: UTType {
        UTType(importedAs: GuitarProFormat.identifier(fileExtension), conformingTo: .data)
    }

    /// Nom par défaut du panneau : le titre de la génération, assaini comme
    /// celui de l'archive de partage.
    static func defaultFileName(for title: String) -> String {
        "\(ShareBundle.sanitizedBase(title)).\(fileExtension)"
    }

    /// Arguments passés au CLI, dans l'ordre du contrat.
    static func arguments(generationDirectory: URL, destination: URL) -> [String] {
        ["--export-gp", generationDirectory.path, "--gp-out", destination.path]
    }

    /// Destination retenue par le panneau. Une annulation, ou une réponse sans
    /// URL, ne produit rien : aucun export n'est lancé.
    static func destination(for response: NSApplication.ModalResponse, url: URL?) -> URL? {
        guard response == .OK, let url else { return nil }
        if url.pathExtension.lowercased() == fileExtension { return url }
        return url.deletingPathExtension().appendingPathExtension(fileExtension)
    }

    /// Écrit le fichier par le CLI et renvoie son URL. Une erreur du moteur
    /// remonte telle quelle, sortie du CLI comprise.
    @discardableResult
    static func create(enginePath: String, generationDirectory: URL, destination: URL) async throws -> URL {
        try await EngineBridge.exportGuitarPro(
            enginePath: enginePath, directory: generationDirectory, destination: destination
        )
        return destination
    }
}

/// Export d'une génération vers un fichier Guitar Pro 5 : panneau
/// d'enregistrement, appel du CLI, puis révélation du fichier dans le Finder.
@MainActor
final class GuitarProExporter: ObservableObject {
    @Published private(set) var isExporting = false
    @Published var errorMessage: String?

    /// Ouvre le panneau d'enregistrement, puis exporte si l'utilisateur valide.
    func export(title: String, generationDirectory: URL, enginePath: String) {
        guard !isExporting else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [GuitarProExport.contentType]
        panel.allowsOtherFileTypes = false
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.nameFieldStringValue = GuitarProExport.defaultFileName(for: title)
        panel.message = "Exporter la génération en Guitar Pro 5."
        panel.prompt = "Exporter"

        guard let destination = GuitarProExport.destination(for: panel.runModal(), url: panel.url) else {
            return
        }
        errorMessage = nil
        isExporting = true
        Task {
            do {
                try await GuitarProExport.create(
                    enginePath: enginePath,
                    generationDirectory: generationDirectory,
                    destination: destination
                )
                isExporting = false
                NSWorkspace.shared.activateFileViewerSelecting([destination])
            } catch {
                isExporting = false
                errorMessage = error.localizedDescription
            }
        }
    }
}

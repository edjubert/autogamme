import AppKit
import Combine
import Foundation
import UniformTypeIdentifiers

enum GuitarProExport {
    static let fileExtension = "gp5"

    static var contentType: UTType {
        UTType(importedAs: GuitarProFormat.identifier(fileExtension), conformingTo: .data)
    }

    static func defaultFileName(for title: String) -> String {
        "\(ShareBundle.sanitizedBase(title)).\(fileExtension)"
    }

    static func arguments(generationDirectory: URL, destination: URL) -> [String] {
        ["--export-gp", generationDirectory.path, "--gp-out", destination.path]
    }

    static func destination(for response: NSApplication.ModalResponse, url: URL?) -> URL? {
        guard response == .OK, let url else { return nil }
        if url.pathExtension.lowercased() == fileExtension { return url }
        return url.deletingPathExtension().appendingPathExtension(fileExtension)
    }

    @discardableResult
    static func create(enginePath: String, generationDirectory: URL, destination: URL) async throws -> URL {
        try await EngineBridge.exportGuitarPro(
            enginePath: enginePath, directory: generationDirectory, destination: destination
        )
        return destination
    }
}

@MainActor
final class GuitarProExporter: ObservableObject {
    @Published private(set) var isExporting = false
    @Published var errorMessage: String?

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

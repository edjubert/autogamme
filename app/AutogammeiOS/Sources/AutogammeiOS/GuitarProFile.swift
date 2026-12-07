import Foundation
import UniformTypeIdentifiers

enum GuitarProFormat {
    static let extensions = ["gp3", "gp4", "gp5", "gpx", "gp7"]

    static func identifier(_ ext: String) -> String { "com.autogamme.guitar-pro.\(ext)" }

    static var importables: [UTType] {
        extensions.compactMap { UTType(importedAs: identifier($0), conformingTo: .data) } + [.data]
    }

    static func supports(_ url: URL) -> Bool {
        extensions.contains(url.pathExtension.lowercased())
    }

    static var acceptedExtensions: String {
        extensions.map { "." + $0 }.joined(separator: ", ")
    }
}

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

struct GuitarProFileReader {
    func read(_ url: URL) throws -> GuitarProFile {
        guard GuitarProFormat.supports(url) else {
            throw GuitarProFileError.unsupportedFormat(url.pathExtension.lowercased())
        }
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

@MainActor
final class GuitarProOpener: ObservableObject {
    @Published var file: GuitarProFile?
    @Published var error: String?

    private let reader: GuitarProFileReader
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

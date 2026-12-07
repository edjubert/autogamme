import AutogammeCore
import Foundation

/// Loads `tablature.json` for the native view, with the PDF as a fallback when
/// the document is missing.
enum TabDocumentLoader {
    static func decode(_ data: Data) -> TabDocument? {
        guard let document = try? JSONDecoder().decode(TabDocument.self, from: data),
              !document.tuning.isEmpty else {
            return nil
        }
        return document
    }

    static func load(from url: URL) -> TabDocument? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return decode(data)
    }
}

extension ImportedScore {
    var tabDocument: TabDocument? {
        guard let url = fileURL(manifest.files.tabJson) else { return nil }
        return TabDocumentLoader.load(from: url)
    }

    var partitionPDFURL: URL? { fileURL("partition.pdf") }
}

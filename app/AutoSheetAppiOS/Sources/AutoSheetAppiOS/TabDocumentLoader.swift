import AutoSheetCore
import Foundation

/// Lecture du document de tablature éditable (`tablature.json`) d'un morceau.
///
/// Ce document remplace le PDF pour l'affichage : il porte la grille de cases,
/// l'accordage et les notes, donc la vue peut recalculer la mise en page pour la
/// largeur de l'écran au lieu de réduire une page A4.
enum TabDocumentLoader {
    /// Décode un document, en refusant ceux qu'on ne saurait pas dessiner.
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
    /// Document de tablature, quand le moteur en a écrit un.
    var tabDocument: TabDocument? {
        guard let url = fileURL(manifest.files.tabJson) else { return nil }
        return TabDocumentLoader.load(from: url)
    }

    /// Partition PDF, par convention de nom dans le dossier du morceau : le
    /// manifeste ne connaît que le SVG.
    var partitionPDFURL: URL? { fileURL("partition.pdf") }
}

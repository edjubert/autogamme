import Foundation
import WebKit

/// Actifs du visualiseur embarqués dans le bundle :
///
/// - `GuitarProPage/` : page propre à iOS (`index.html`, `viewer.js`) ;
/// - `alphaTab/` : moteur alphaTab, police Bravura, soundfont et licences,
///   partagés avec l'app macOS (`app/AutoSheetApp/Resources/alphaTab`), montés
///   en référence de dossier par `project.yml`.
enum AlphaTabAssets {
    static let scheme = "autosheet"
    static let host = "alphatab"

    static var pageRoot: URL? {
        Bundle.main.url(forResource: "GuitarProPage", withExtension: nil)
    }

    static var assetsRoot: URL? {
        Bundle.main.url(forResource: "alphaTab", withExtension: nil)
    }

    /// Page servie par le handler de schéma : alphaTab y charge son Worker, sa
    /// police et sa soundfont depuis la même origine.
    static var page: URL? {
        URL(string: "\(scheme)://\(host)/index.html")
    }

    static var isAvailable: Bool {
        pageRoot != nil && assetsRoot != nil && page != nil
    }
}

/// Sert la page, les actifs alphaTab et la partition via `autosheet://`.
///
/// Un chargement en `file://` casse le Worker d'alphaTab (origine opaque) et le
/// chargement de la police : d'où ce schéma dédié, entièrement local. La page
/// et les actifs vivent dans deux dossiers du bundle ; la page est cherchée en
/// premier.
final class AlphaTabSchemeHandler: NSObject, WKURLSchemeHandler {
    private let pageRoot: URL?
    private let assetsRoot: URL?
    private let score: Data
    private let queue = DispatchQueue(label: "com.autosheet.alphatab.scheme")
    private let lock = NSLock()
    private var stopped: Set<ObjectIdentifier> = []

    init(
        score: Data,
        pageRoot: URL? = AlphaTabAssets.pageRoot,
        assetsRoot: URL? = AlphaTabAssets.assetsRoot
    ) {
        self.score = score
        self.pageRoot = pageRoot
        self.assetsRoot = assetsRoot
        super.init()
    }

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        let identity = ObjectIdentifier(task)
        guard let url = task.request.url else {
            finish(task, mime: "text/plain", body: Data(), status: 400)
            return
        }
        queue.async { [weak self] in
            guard let self else { return }
            let reponse = self.response(for: url)
            DispatchQueue.main.async {
                guard !self.isStopped(identity) else { return }
                if let reponse {
                    self.finish(task, mime: reponse.mime, body: reponse.body, status: 200)
                } else {
                    self.finish(task, mime: "text/plain", body: Data("introuvable".utf8), status: 404)
                }
            }
        }
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {
        lock.lock()
        stopped.insert(ObjectIdentifier(task))
        lock.unlock()
    }

    private func isStopped(_ identity: ObjectIdentifier) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return stopped.contains(identity)
    }

    private func finish(_ task: WKURLSchemeTask, mime: String, body: Data, status: Int) {
        let url = task.request.url ?? URL(string: "\(AlphaTabAssets.scheme)://\(AlphaTabAssets.host)/")!
        // Réponse HTTP plutôt que brute : le type MIME doit rester nu
        // (« text/html », pas « text/html; charset ») et alphaTab lit le code
        // de statut de son XHR.
        var entetes = ["Content-Length": String(body.count), "Cache-Control": "no-store"]
        if !mime.isEmpty { entetes["Content-Type"] = mime }
        let reponse = HTTPURLResponse(
            url: url,
            statusCode: status,
            httpVersion: "HTTP/1.1",
            headerFields: entetes
        )!
        task.didReceive(reponse)
        task.didReceive(body)
        task.didFinish()
    }

    private func response(for url: URL) -> (mime: String, body: Data)? {
        if url.path == "/score" {
            return ("application/octet-stream", score)
        }
        let chemin = url.path.isEmpty || url.path == "/" ? "index.html" : String(url.path.dropFirst())
        // La page iOS est cherchée avant les actifs partagés : elle ne contient
        // que des fichiers propres à iOS.
        for racine in [pageRoot, assetsRoot].compactMap({ $0 }) {
            guard let contenu = Self.read(chemin, in: racine) else { continue }
            return (Self.mimeType(for: chemin), contenu)
        }
        return nil
    }

    /// Lit un fichier du dossier en refusant toute remontée hors de celui-ci.
    private static func read(_ chemin: String, in racine: URL) -> Data? {
        let dossier = racine.standardizedFileURL
        let fichier = dossier.appendingPathComponent(chemin).standardizedFileURL
        guard fichier.path.hasPrefix(dossier.path + "/") else { return nil }
        return try? Data(contentsOf: fichier)
    }

    private static func mimeType(for chemin: String) -> String {
        switch (chemin as NSString).pathExtension.lowercased() {
        case "html": return "text/html"
        case "js": return "text/javascript"
        case "css": return "text/css"
        case "woff2": return "font/woff2"
        case "woff": return "font/woff"
        case "otf": return "font/otf"
        default: return "application/octet-stream"
        }
    }
}

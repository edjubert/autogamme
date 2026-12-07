import AppKit
import SwiftUI
import UniformTypeIdentifiers
import WebKit

enum GuitarProFormat {
    static let extensions = ["gp3", "gp4", "gp5", "gpx", "gp7"]

    static func identifier(_ ext: String) -> String { "com.autogamme.guitar-pro.\(ext)" }

    static var importables: [UTType] {
        extensions.compactMap { UTType(importedAs: identifier($0), conformingTo: .data) } + [.data]
    }

    static func supports(_ url: URL) -> Bool {
        extensions.contains(url.pathExtension.lowercased())
    }
}

struct GuitarProFile: Identifiable {
    let id = UUID()
    let url: URL
    let data: Data
}

@MainActor
final class GuitarProOpener: ObservableObject {
    @Published var isImporting = false
    @Published var file: GuitarProFile?
    @Published var error: String?

    func open(_ url: URL) {
        guard GuitarProFormat.supports(url) else {
            let format = url.pathExtension.isEmpty ? "inconnu" : ".\(url.pathExtension.lowercased())"
            let acceptes = GuitarProFormat.extensions.map { "." + $0 }.joined(separator: ", ")
            error = "Format non pris en charge : \(format). Formats acceptés : \(acceptes)."
            return
        }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            file = GuitarProFile(url: url, data: try Data(contentsOf: url))
        } catch {
            self.error = "Le fichier « \(url.lastPathComponent) » n'a pas pu être lu : \(error.localizedDescription)"
        }
    }
}

enum AlphaTabAssets {
    static let root: URL? = Bundle.module.url(forResource: "alphaTab", withExtension: nil)

    static var page: URL? {
        URL(string: "\(AlphaTabSchemeHandler.scheme)://\(AlphaTabSchemeHandler.host)/index.html")
    }
}

final class AlphaTabSchemeHandler: NSObject, WKURLSchemeHandler {
    static let scheme = "autogamme"
    static let host = "alphatab"

    private let assetsRoot: URL?
    private let score: Data
    private let queue = DispatchQueue(label: "com.autogamme.alphatab.scheme")
    private let lock = NSLock()
    private var stopped: Set<ObjectIdentifier> = []

    init(score: Data, assetsRoot: URL? = AlphaTabAssets.root) {
        self.score = score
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
        let url = task.request.url ?? URL(string: "\(Self.scheme)://\(Self.host)/")!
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
        guard let assetsRoot else { return nil }
        let chemin = url.path.isEmpty || url.path == "/" ? "index.html" : String(url.path.dropFirst())
        let fichier = assetsRoot.appendingPathComponent(chemin).standardizedFileURL
        guard fichier.path.hasPrefix(assetsRoot.standardizedFileURL.path),
              let contenu = try? Data(contentsOf: fichier)
        else { return nil }
        return (Self.mimeType(for: fichier.pathExtension), contenu)
    }

    private static func mimeType(for ext: String) -> String {
        switch ext.lowercased() {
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

@MainActor
final class GuitarProSession: ObservableObject {
    @Published var title = ""
    @Published var artist = ""
    @Published var tracks: [String] = []
    @Published var measures = 0
    @Published var isPlayerReady = false
    @Published var isPlaying = false
    @Published var isRendering = true
    @Published var error: String?

    @Published var trackIndex = 0
}

@MainActor
final class AlphaTabBridge: ObservableObject {
    weak var coordinator: AlphaTabWebView.Coordinator?

    func lecturePause() { coordinator?.togglePlayback() }
}

struct AlphaTabWebView: NSViewRepresentable {
    let file: GuitarProFile
    let session: GuitarProSession
    let bridge: AlphaTabBridge

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.setURLSchemeHandler(
            AlphaTabSchemeHandler(score: file.data),
            forURLScheme: AlphaTabSchemeHandler.scheme
        )
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.userContentController.add(context.coordinator, name: Coordinator.name)
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        context.coordinator.webView = webView
        bridge.coordinator = context.coordinator
        if let page = AlphaTabAssets.page {
            webView.load(URLRequest(url: page))
        } else {
            session.error = "Les actifs alphaTab sont absents du bundle (Resources/alphaTab)."
        }
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        context.coordinator.selectTrack(session.trackIndex)
    }

    func makeCoordinator() -> Coordinator { Coordinator(session: session) }

    static func dismantleNSView(_ webView: WKWebView, coordinator: Coordinator) {
        coordinator.stopPlayback()
        webView.configuration.userContentController.removeScriptMessageHandler(forName: Coordinator.name)
        webView.navigationDelegate = nil
        webView.stopLoading()
    }

    @MainActor
    final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        static let name = "autogamme"

        let session: GuitarProSession
        weak var webView: WKWebView?
        private var requestedTrack = 0

        init(session: GuitarProSession) {
            self.session = session
        }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let payload = message.body as? [String: Any],
                  let type = payload["type"] as? String else { return }
            switch type {
            case "chargé":
                session.title = payload["titre"] as? String ?? ""
                session.artist = payload["artiste"] as? String ?? ""
                session.tracks = payload["pistes"] as? [String] ?? []
                session.measures = payload["mesures"] as? Int ?? 0
                session.trackIndex = 0
                requestedTrack = 0
                session.error = nil
            case "rendu":
                session.isRendering = false
                session.error = nil
            case "lecteur":
                session.isPlayerReady = true
            case "lecture":
                session.isPlaying = payload["actif"] as? Bool ?? false
            case "erreur":
                session.isRendering = false
                session.isPlaying = false
                session.error = payload["message"] as? String ?? "Lecture impossible."
            default:
                break
            }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            session.isRendering = false
            session.error = "La page de rendu n'a pas pu être chargée : \(error.localizedDescription)"
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            self.webView(webView, didFail: navigation, withError: error)
        }

        func togglePlayback() {
            run("window.autogamme && window.autogamme.lecturePause()")
        }

        func selectTrack(_ index: Int) {
            guard requestedTrack != index else { return }
            requestedTrack = index
            run("window.autogamme && window.autogamme.piste(\(index))")
        }

        func stopPlayback() {
            run("window.autogamme && window.autogamme.stop()")
        }

        private func run(_ script: String) {
            webView?.evaluateJavaScript(script) { _, error in
                guard let error else { return }
                Task { @MainActor in
                    self.session.error = "Commande ignorée par la page de rendu : \(error.localizedDescription)"
                }
            }
        }
    }
}

struct GuitarProViewerSheet: View {
    let file: GuitarProFile
    @Environment(\.dismiss) private var dismiss
    @StateObject private var session = GuitarProSession()
    @StateObject private var bridge = AlphaTabBridge()

    var body: some View {
        VStack(spacing: 0) {
            entete
            Divider()
            ZStack {
                Color(white: 0.98)
                AlphaTabWebView(file: file, session: session, bridge: bridge)
                    .opacity(session.error == nil ? 1 : 0)
                if let error = session.error {
                    MessageIllisible(message: error, nom: file.url.lastPathComponent)
                } else if session.isRendering {
                    ProgressView("Rendu de la tablature…")
                }
            }
            Divider()
            barreLecture
        }
        .frame(minWidth: 880, minHeight: 620)
        .background(Color.black.opacity(0.85))
        .task {
            try? await Task.sleep(for: .seconds(20))
            if session.isRendering, session.error == nil {
                session.error = "Le fichier n'a pas pu être lu : aucun rendu après 20 secondes."
            }
        }
    }

    private var entete: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(session.title.isEmpty ? file.url.lastPathComponent : session.title)
                    .font(.headline)
                    .lineLimit(1)
                Text(sousTitre)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            Button {
                dismiss()
            } label: {
                Label("Fermer", systemImage: "xmark")
            }
            .keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private var sousTitre: String {
        var morceaux: [String] = []
        if !session.artist.isEmpty { morceaux.append(session.artist) }
        morceaux.append(file.url.lastPathComponent)
        if session.measures > 0 { morceaux.append("\(session.measures) mesure(s)") }
        return morceaux.joined(separator: " · ")
    }

    private var barreLecture: some View {
        HStack(spacing: 12) {
            Button {
                bridge.lecturePause()
            } label: {
                Label(session.isPlaying ? "Pause" : "Lecture",
                      systemImage: session.isPlaying ? "pause.fill" : "play.fill")
                    .frame(minWidth: 84)
            }
            .disabled(session.error != nil || !session.isPlayerReady)

            if session.tracks.count > 1 {
                Picker("Piste", selection: $session.trackIndex) {
                    ForEach(Array(session.tracks.enumerated()), id: \.offset) { index, nom in
                        Text(nom).tag(index)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .frame(maxWidth: 280)
            } else if let nom = session.tracks.first {
                Text(nom).foregroundStyle(.secondary)
            }

            Spacer()
            Text(session.isPlayerReady ? "Soundfont chargée" : "Préparation du lecteur…")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text("Lecture seule").font(.caption).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }
}

private struct MessageIllisible: View {
    let message: String
    let nom: String

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 28))
                .foregroundStyle(.orange)
            Text("Fichier illisible")
                .font(.headline)
            Text(nom).foregroundStyle(.secondary)
            Text(message)
                .font(.callout)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 460)
            Text("Formats acceptés : \(GuitarProFormat.extensions.map { "." + $0 }.joined(separator: ", ")).")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .padding(24)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
    }
}

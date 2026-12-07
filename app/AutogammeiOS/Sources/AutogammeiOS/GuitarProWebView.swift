import SwiftUI
import WebKit

/// État exposé par la page alphaTab : titre, pistes, lecture, erreurs.
@MainActor
final class GuitarProSession: ObservableObject {
    @Published var title = ""
    @Published var artist = ""
    @Published var tracks: [String] = []
    @Published var measures = 0
    @Published var isPlayerReady = false
    @Published var isPlaying = false
    @Published var isRendering = true
    /// iOS a refusé de démarrer l'audio : la page propose un appui pour le
    /// débloquer, la barre de lecture le signale.
    @Published var audioBlocked = false
    @Published var error: String?

    /// Rang de la piste affichée : alphaTab rend et joue la piste choisie.
    @Published var trackIndex = 0
}

/// Commandes envoyées à la page alphaTab depuis les contrôles SwiftUI.
@MainActor
final class AlphaTabBridge: ObservableObject {
    weak var coordinator: AlphaTabWebView.Coordinator?

    func togglePlayback() { coordinator?.togglePlayback() }
}

/// WKWebView de la page alphaTab, avec le pont de messages vers la session.
struct AlphaTabWebView: UIViewRepresentable {
    let file: GuitarProFile
    let session: GuitarProSession
    let bridge: AlphaTabBridge

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.setURLSchemeHandler(
            AlphaTabSchemeHandler(score: file.data),
            forURLScheme: AlphaTabAssets.scheme
        )
        // Le bouton Lecture fournit le geste attendu par SwiftUI, mais
        // `evaluateJavaScript` n'est pas un geste utilisateur pour WebKit : on
        // lève donc l'exigence d'autoplay pour que la commande démarre l'audio.
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.allowsInlineMediaPlayback = true
        configuration.userContentController.add(context.coordinator, name: Coordinator.name)
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        // La page gère elle-même ses marges et son défilement.
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        context.coordinator.webView = webView
        bridge.coordinator = context.coordinator
        if let page = AlphaTabAssets.page, AlphaTabAssets.isAvailable {
            webView.load(URLRequest(url: page))
        } else {
            session.isRendering = false
            session.error = "Les actifs alphaTab sont absents de l'app (dossier GuitarProPage ou alphaTab)."
        }
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        context.coordinator.selectTrack(session.trackIndex)
    }

    func makeCoordinator() -> Coordinator { Coordinator(session: session) }

    static func dismantleUIView(_ webView: WKWebView, coordinator: Coordinator) {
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
                // Ne pas effacer une erreur déjà signalée : alphaTab rend une
                // page vide après un import refusé, et le message disparaîtrait.
                session.isRendering = false
            case "lecteur":
                session.isPlayerReady = true
            case "lecture":
                session.isPlaying = payload["actif"] as? Bool ?? false
            case "son":
                session.audioBlocked = !(payload["actif"] as? Bool ?? true)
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

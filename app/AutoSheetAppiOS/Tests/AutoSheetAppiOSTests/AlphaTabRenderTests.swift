import SwiftUI
import WebKit
import XCTest
@testable import AutoSheetAppiOS

/// Test d'intégration : la partition GP5 de référence est chargée dans une
/// WKWebView par le même `WKURLSchemeHandler` que l'app, alphaTab l'importe en
/// JavaScript, rend portées + tablature, prépare sa soundfont et joue.
@MainActor
final class AlphaTabRenderTests: XCTestCase {
    private var window: UIWindow!
    private var host: UIViewController!
    private var session: GuitarProSession!
    private var bridge: AlphaTabBridge!

    override func setUpWithError() throws {
        session = GuitarProSession()
        bridge = AlphaTabBridge()
        host = UIViewController()
        window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = host
        window.makeKeyAndVisible()
    }

    override func tearDownWithError() throws {
        // Le démontage coupe la lecture et le handler de messages.
        if let webView = bridge.coordinator?.webView,
           let coordinator = bridge.coordinator {
            AlphaTabWebView.dismantleUIView(webView, coordinator: coordinator)
        }
        host = nil
        window.isHidden = true
        window = nil
        session = nil
        bridge = nil
    }

    func testRendersAndPlaysFixture() async throws {
        let file = try fixtureFile()
        attach(file: file)

        let ready = await attendreRendu(timeout: 40)
        XCTAssertTrue(ready, "alphaTab n'a pas rendu la partition : \(etatCourant)")
        XCTAssertEqual(session.measures, 2, "mesures lues : \(session.measures)")
        XCTAssertEqual(session.tracks, ["Fixtures"], "pistes lues : \(session.tracks)")
        XCTAssertEqual(session.title, "Fixtures", "titre lu : \(session.title)")
        XCTAssertFalse(session.isRendering)
        XCTAssertTrue(session.isPlayerReady, "la soundfont n'a pas été chargée")
        XCTAssertNil(session.error)

        let etat = try await etatJS()
        let notes = etat["notes"] as? [[String: Any]] ?? []
        XCTAssertEqual(notes.count, 6, "notes relues : \(notes)")
        XCTAssertEqual(etat["rendu"] as? Bool, true)
        XCTAssertEqual(etat["chargement"] as? String, "Chargé")

        // Le bouton Lecture de la feuille passe par ce pont : même chemin.
        bridge.togglePlayback()
        let avance = await attendreLecture(timeout: 15)
        let positionAtteinte = (try? await position()) ?? 0
        let diagnostic = "position \(positionAtteinte), bloqué=\(session.audioBlocked), avance=\(avance)"
        print("lecture : \(diagnostic)")
        // Sans appui réel, iOS peut refuser de démarrer l'audio : la page doit
        // alors annoncer son secours plutôt que de rester silencieuse.
        XCTAssertTrue(
            avance || session.audioBlocked,
            "lecture muette et sans secours annoncé : \(diagnostic)"
        )
        XCTAssertTrue(session.isPlaying, diagnostic)

        bridge.coordinator?.stopPlayback()
        try? await Task.sleep(for: .milliseconds(300))
        XCTAssertFalse(session.isPlaying)
    }

    func testReportsUnreadableFile() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("illisible.gp5")
        try Data(repeating: 0x42, count: 2048).write(to: url)
        attach(file: GuitarProFile(url: url, data: try Data(contentsOf: url)))

        let death = Date().addingTimeInterval(30)
        while Date() < death, session.error == nil {
            try await Task.sleep(for: .milliseconds(200))
        }
        if session.error == nil {
            let page = (try? await etatJS()) ?? [:]
            XCTFail("aucune erreur signalée (rendu=\(session.isRendering), mesures=\(session.measures), page=\(page))")
            return
        }
        XCTAssertFalse(session.error?.isEmpty ?? true)
        XCTAssertFalse(session.isRendering)
    }

    // MARK: - Mise en place

    private func attach(file: GuitarProFile) {
        let controller = UIHostingController(
            rootView: AlphaTabWebView(file: file, session: session, bridge: bridge)
        )
        host.addChild(controller)
        controller.view.frame = host.view.bounds
        controller.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        host.view.addSubview(controller.view)
        controller.didMove(toParent: host)
    }

    private func fixtureFile() throws -> GuitarProFile {
        let url = try XCTUnwrap(
            TestFixtures.guitarProFixture,
            "fixture GP5 absente du bundle de l'app"
        )
        return GuitarProFile(url: url, data: try Data(contentsOf: url))
    }

    /// Le chargement + rendu + soundfont prend quelques secondes au simulateur.
    private func attendreRendu(timeout: TimeInterval) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if session.error != nil { return false }
            if !session.isRendering, session.isPlayerReady { return true }
            try? await Task.sleep(for: .milliseconds(200))
        }
        return false
    }

    private func attendreLecture(timeout: TimeInterval) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if session.error != nil { return false }
            if let position = try? await position(), position > 0 { return true }
            try? await Task.sleep(for: .milliseconds(250))
        }
        return false
    }

    // MARK: - Lecture de la page

    private var etatCourant: String {
        "rendu=\(session.isRendering) lecteur=\(session.isPlayerReady) erreur=\(session.error ?? "aucune")"
    }

    private func position() async throws -> Double {
        let value = try await eval("window.autosheet.position()")
        return (value as? NSNumber)?.doubleValue ?? 0
    }

    private func etatJS() async throws -> [String: Any] {
        let value = try await eval("JSON.stringify(window.__etat || {})")
        let text = value as? String ?? "{}"
        return try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]
        )
    }

    private func eval(_ script: String) async throws -> Any? {
        let webView = try XCTUnwrap(bridge.coordinator?.webView, "WKWebView absente")
        return try await webView.evaluateJavaScript(script)
    }
}

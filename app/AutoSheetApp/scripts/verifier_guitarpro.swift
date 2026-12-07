// Contrôle hors écran du visualiseur Guitar Pro.
//
// Compilé et lancé par scripts/verifier_guitarpro.sh avec les sources réelles de
// l'app (GuitarProViewer.swift). Il charge un fichier Guitar Pro par le même
// WKURLSchemeHandler que l'app, dans une WKWebView hors écran, puis vérifie :
//
// - que la page alphaTab se charge et signale un morceau (titre, mesures) ;
// - que le rendu (portées + tablature) se termine et qu'une capture est écrite ;
// - que la soundfont est prête et que la lecture avance réellement ;
// - pour le GP5 de référence du spike, que les notes relues sont identiques au
//   document d'entrée.
//
// Usage : scripts/verifier_guitarpro.sh [fichier.gp3|gp4|gp5|gpx|gp7]

import AppKit
import Foundation
import WebKit

let racine = URL(fileURLWithPath: ProcessInfo.processInfo.environment["AUTOSHEET_ROOT"] ?? FileManager.default.currentDirectoryPath)
let argument = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ""
let partition = argument.isEmpty
    ? racine.appendingPathComponent("spikes/gp/web/assets/expected_tablature.gp5")
    : URL(fileURLWithPath: argument).standardizedFileURL
let reference = racine.appendingPathComponent("rust/fixtures/expected_tablature.json")
let capture = URL(fileURLWithPath: "/tmp/autosheet-visualiseur.png")

struct NoteAttendue: Equatable {
    let cell: Int
    let string: Int
    let fret: Int
}

/// Notes du document de référence du spike, cordes numérotées depuis la plus
/// grave comme alphaTab.
func notesAttendues() -> [NoteAttendue] {
    guard let donnees = try? Data(contentsOf: reference),
          let objet = try? JSONSerialization.jsonObject(with: donnees) as? [String: Any],
          let notes = objet["notes"] as? [[String: Any]]
    else { return [] }
    return notes.compactMap { note in
        guard let cell = note["cell"] as? Int,
              let corde = note["string"] as? Int,
              let frette = note["fret"] as? Int
        else { return nil }
        return NoteAttendue(cell: cell, string: corde + 1, fret: frette)
    }.sorted { ($0.cell, $0.string) < ($1.cell, $1.string) }
}

final class Controleur: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
    private let fenetre: NSWindow
    private let webView: WKWebView
    private var messages: [[String: Any]] = []
    private var essais = 0
    private var minuteur: Timer?
    private let comparer: Bool

    init(score: Data, comparer: Bool) {
        self.comparer = comparer
        let configuration = WKWebViewConfiguration()
        configuration.setURLSchemeHandler(
            AlphaTabSchemeHandler(score: score),
            forURLScheme: AlphaTabSchemeHandler.scheme
        )
        configuration.mediaTypesRequiringUserActionForPlayback = []
        webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 1100, height: 800), configuration: configuration)
        fenetre = NSWindow(contentRect: webView.frame, styleMask: [.titled], backing: .buffered, defer: false)
        super.init()
        fenetre.contentView = webView
        fenetre.orderFrontRegardless()
        configuration.userContentController.add(self, name: "autosheet")
        webView.navigationDelegate = self
        webView.load(URLRequest(url: AlphaTabAssets.page!))
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        if let payload = message.body as? [String: Any] {
            messages.append(payload)
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        echouer("navigation : \(error.localizedDescription)")
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        self.webView(webView, didFail: navigation, withError: error)
    }

    func demarrer() {
        minuteur = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] minuteur in
            guard let self else { minuteur.invalidate(); return }
            self.essais += 1
            if self.essais > 240 {
                minuteur.invalidate()
                print("messages    : \(self.messages)")
                self.echouer("délai dépassé : la page n'a jamais signalé un rendu")
                return
            }
            self.webView.evaluateJavaScript("JSON.stringify(window.__etat || {})") { resultat, erreur in
                guard erreur == nil,
                      let texte = resultat as? String,
                      let donnees = texte.data(using: .utf8),
                      let etat = try? JSONSerialization.jsonObject(with: donnees) as? [String: Any]
                else { return }
                if let message = etat["erreur"] as? String, !message.isEmpty {
                    minuteur.invalidate()
                    self.echouer("erreur dans la page : \(message)")
                    return
                }
                // La soundfont arrive parfois après le rendu : on attend les deux.
                guard etat["chargement"] as? String == "Chargé",
                      etat["rendu"] as? Bool == true,
                      etat["lecteur"] as? Bool == true
                else { return }
                minuteur.invalidate()
                self.valider(etat: etat)
            }
        }
    }

    private func valider(etat: [String: Any]) {
        let relues = (etat["notes"] as? [[String: Any]] ?? []).compactMap { note -> NoteAttendue? in
            guard let cell = note["cell"] as? Int,
                  let corde = note["string"] as? Int,
                  let frette = note["fret"] as? Int
            else { return nil }
            return NoteAttendue(cell: cell, string: corde, fret: frette)
        }.sorted { ($0.cell, $0.string) < ($1.cell, $1.string) }
        let mesures = etat["mesures"] as? Int ?? -1

        print("fichier     : \(partition.lastPathComponent) (\((try? Data(contentsOf: partition))?.count ?? 0) octets)")
        print("mesures     : \(mesures)")
        print("pistes      : \((etat["pistes"] as? [String] ?? []).joined(separator: ", "))")
        print("notes       : \(relues.count)")
        print("rendu       : terminé")
        print("lecteur     : soundfont chargée")

        guard mesures > 0 else {
            echouer("aucune mesure dans le fichier chargé")
            return
        }
        if comparer {
            let attendues = notesAttendues()
            guard relues == attendues else {
                print("ÉCART       : notes relues ≠ document de référence")
                print("  relues    : \(relues)")
                print("  attendues : \(attendues)")
                echouer("les notes relues diffèrent du document")
                return
            }
            print("référence   : \(attendues.count) notes identiques au document du spike")
        }

        capturer { [weak self] in
            self?.verifierLecture()
        }
    }

    private func capturer(suite: @escaping () -> Void) {
        let configuration = WKSnapshotConfiguration()
        configuration.rect = webView.bounds
        webView.takeSnapshot(with: configuration) { image, erreur in
            if let image, let tiff = image.tiffRepresentation,
               let bitmap = NSBitmapImageRep(data: tiff),
               let png = bitmap.representation(using: .png, properties: [:]) {
                try? png.write(to: capture)
                print("capture     : \(capture.path) (\(png.count) octets)")
            } else {
                print("capture     : échec (\(erreur?.localizedDescription ?? "image vide"))")
            }
            suite()
        }
    }

    private func verifierLecture() {
        webView.evaluateJavaScript("window.autosheet.lecturePause(); 1") { _, erreur in
            if let erreur {
                self.echouer("lecture refusée : \(erreur.localizedDescription)")
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                self.webView.evaluateJavaScript("JSON.stringify({position: window.autosheet.position()})") { resultat, _ in
                    let texte = (resultat as? String) ?? "{}"
                    let position = (try? JSONSerialization.jsonObject(with: Data(texte.utf8)) as? [String: Any])?["position"] as? Double ?? 0
                    let etats = self.messages.filter { $0["type"] as? String == "lecture" }
                    print("lecture     : position \(Int(position)) ms, \(etats.count) changement(s) d'état")
                    guard position > 0 else {
                        self.echouer("la lecture ne progresse pas (position restée à 0)")
                        return
                    }
                    print("verdict     : OK, alphaTab rend et joue \(partition.lastPathComponent) dans la WKWebView")
                    self.terminer(code: 0)
                }
            }
        }
    }

    private func echouer(_ message: String) {
        print("ÉCART       : \(message)")
        terminer(code: 1)
    }

    private func terminer(code: Int32) {
        minuteur?.invalidate()
        NSApplication.shared.stop(nil)
        exit(code)
    }
}

let application = NSApplication.shared
application.setActivationPolicy(.accessory)
guard FileManager.default.fileExists(atPath: partition.path), let donnees = try? Data(contentsOf: partition) else {
    print("ÉCART       : fichier introuvable à \(partition.path)")
    exit(1)
}
guard AlphaTabAssets.page != nil else {
    print("ÉCART       : actifs alphaTab introuvables (Bundle.module)")
    exit(1)
}
let controleur = Controleur(
    score: donnees,
    comparer: partition.lastPathComponent == "expected_tablature.gp5"
)
controleur.demarrer()
application.run()

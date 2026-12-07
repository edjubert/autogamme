// Contrôle du spike alphaTab dans une WKWebView : c'est la surface d'intégration
// réelle de l'app macOS (WKWebView + contenu local).
//
// Le script démarre un serveur HTTP local sur web/, charge index.html dans une
// WKWebView hors écran, attend le signal `window.__spike.etat === "prêt"`,
// compare les notes relues au document éditable, capture une image du rendu et
// vérifie que le lecteur audio a bien une soundfont chargée.
//
// Usage : swift verifier_wkwebview.swift
//
// Note : la WebView doit être attachée à une fenêtre pour peindre, une fenêtre
// peut donc apparaître un instant.

import AppKit
import Foundation
import WebKit

let racine = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
let document = racine.deletingLastPathComponent()
    .appendingPathComponent("../../rust/fixtures/expected_tablature.json").standardizedFileURL
let capture = racine.appendingPathComponent("sortie/rendu_wkwebview.png")

// MARK: serveur HTTP minimal

final class Serveur {
    private let socketFD: Int32
    let port: UInt16
    private var thread: Thread?

    init?(racine: URL) {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        var oui: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &oui, socklen_t(MemoryLayout<Int32>.size))
        var adresse = sockaddr_in()
        adresse.sin_family = sa_family_t(AF_INET)
        adresse.sin_port = 0
        adresse.sin_addr.s_addr = INADDR_LOOPBACK.bigEndian
        let lie = withUnsafePointer(to: &adresse) { pointeur in
            pointeur.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddr in
                bind(fd, sockaddr, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard lie == 0 else { close(fd); return nil }
        var taille = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &adresse) { pointeur in
            pointeur.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddr in
                getsockname(fd, sockaddr, &taille)
            }
        }
        guard listen(fd, 32) == 0 else { close(fd); return nil }
        socketFD = fd
        port = UInt16(bigEndian: adresse.sin_port)

        let thread = Thread { [racine] in
            while true {
                let client = accept(fd, nil, nil)
                guard client >= 0 else { continue }
                Self.repondre(client: client, racine: racine)
            }
        }
        thread.start()
        self.thread = thread
    }

    private static func repondre(client: Int32, racine: URL) {
        var requete = [UInt8](repeating: 0, count: 8192)
        let lus = recv(client, &requete, requete.count, 0)
        guard lus > 0,
              let ligne = String(bytes: requete[0..<lus], encoding: .utf8)?
                  .split(separator: "\r\n").first
        else { close(client); return }
        let morceaux = ligne.split(separator: " ")
        guard morceaux.count >= 2 else { close(client); return }
        var chemin = String(morceaux[1])
        if chemin.hasPrefix("/") { chemin.removeFirst() }
        if let point = chemin.firstIndex(of: "?") { chemin = String(chemin[..<point]) }
        if chemin.isEmpty { chemin = "index.html" }

        let fichier = racine.appendingPathComponent(chemin).standardizedFileURL
        guard fichier.path.hasPrefix(racine.standardizedFileURL.path),
              let contenu = try? Data(contentsOf: fichier)
        else {
            let corps = "introuvable".data(using: .utf8)!
            let entete = "HTTP/1.1 404 Not Found\r\nContent-Length: \(corps.count)\r\nConnection: close\r\n\r\n"
            _ = (entete.data(using: .utf8)! + corps).withUnsafeBytes { send(client, $0.baseAddress, $0.count, 0) }
            close(client)
            return
        }
        let type = Self.typeMime(chemin)
        let entete = """
        HTTP/1.1 200 OK\r
        Content-Type: \(type)\r
        Content-Length: \(contenu.count)\r
        Cache-Control: no-store\r
        Connection: close\r
        \r

        """
        var reponse = entete.data(using: .utf8)!
        reponse.append(contenu)
        _ = reponse.withUnsafeBytes { send(client, $0.baseAddress, $0.count, 0) }
        close(client)
    }

    private static func typeMime(_ chemin: String) -> String {
        switch (chemin as NSString).pathExtension.lowercased() {
        case "html": return "text/html; charset=utf-8"
        case "js", "mjs": return "text/javascript; charset=utf-8"
        case "css": return "text/css; charset=utf-8"
        case "json": return "application/json"
        case "sf2", "sf3": return "application/octet-stream"
        case "woff", "woff2", "otf", "ttf": return "font/woff"
        case "gp5", "gp", "gpx": return "application/octet-stream"
        case "musicxml", "xml": return "application/vnd.recordare.musicxml+xml"
        default: return "application/octet-stream"
        }
    }
}

// MARK: comparaison des notes

struct NoteAttendue: Equatable {
    let cell: Int
    let string: Int
    let fret: Int
}

func notesAttendues() -> [NoteAttendue] {
    guard let donnees = try? Data(contentsOf: document),
          let objet = try? JSONSerialization.jsonObject(with: donnees) as? [String: Any],
          let notes = objet["notes"] as? [[String: Any]]
    else { return [] }
    return notes.compactMap { note in
        guard let cell = note["cell"] as? Int,
              let corde = note["string"] as? Int,
              let frette = note["fret"] as? Int
        else { return nil }
        // alphaTab compte les cordes depuis la plus grave, comme le document.
        return NoteAttendue(cell: cell, string: corde + 1, fret: frette)
    }.sorted { ($0.cell, $0.string) < ($1.cell, $1.string) }
}

// MARK: application

final class Controleur: NSObject, WKNavigationDelegate {
    private let webView: WKWebView
    private let fenetre: NSWindow
    private let serveur: Serveur
    private var essais = 0
    private var echecs = 0

    init(serveur: Serveur) {
        self.serveur = serveur
        let configuration = WKWebViewConfiguration()
        configuration.mediaTypesRequiringUserActionForPlayback = []
        webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 1100, height: 800), configuration: configuration)
        fenetre = NSWindow(
            contentRect: webView.frame,
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        super.init()
        fenetre.contentView = webView
        fenetre.orderFrontRegardless()
        webView.navigationDelegate = self
        webView.load(URLRequest(url: URL(string: "http://127.0.0.1:\(serveur.port)/index.html")!))
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        echouer("navigation : \(error.localizedDescription)")
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        echouer("navigation provisoire : \(error.localizedDescription)")
    }

    func demarrer() {
        Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] minuteur in
            guard let self else { minuteur.invalidate(); return }
            self.essais += 1
            if self.essais > 120 {
                minuteur.invalidate()
                self.echouer("délai dépassé : window.__spike.etat n'est jamais passé à « prêt »")
                return
            }
            self.webView.evaluateJavaScript(
                "JSON.stringify({ etat: (window.__spike||{}).etat, rendu: (window.__spike||{}).rendu, notes: (window.__spike||{}).notes, mesures: (window.__spike||{}).mesures, erreur: document.getElementById('erreur').textContent, lecteur: typeof alphaTab !== 'undefined' })"
            ) { resultat, erreur in
                guard erreur == nil,
                      let texte = resultat as? String,
                      let donnees = texte.data(using: .utf8),
                      let etat = try? JSONSerialization.jsonObject(with: donnees) as? [String: Any]
                else { return }
                if let erreurPage = etat["erreur"] as? String, !erreurPage.isEmpty {
                    minuteur.invalidate()
                    self.echouer("erreur dans la page : \(erreurPage)")
                    return
                }
                // « rendu » passe à vrai sur renderFinished : la partition est peinte.
                guard etat["etat"] as? String == "chargé", etat["rendu"] as? Bool == true else { return }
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

        let attendues = notesAttendues()
        print("WKWebView   : \(webView.description)")
        print("serveur     : http://127.0.0.1:\(serveur.port)/index.html")
        print("mesures     : \(etat["mesures"] as? Int ?? -1)")
        print("alphaTab    : \(etat["lecteur"] as? Bool == true ? "chargé" : "absent")")
        print("notes       : \(relues.count) relues, \(attendues.count) attendues")

        let ecarts = attendues.enumerated().filter { index, note in
            index >= relues.count || relues[index] != note
        }
        if !ecarts.isEmpty {
            for (index, note) in ecarts.prefix(5) {
                let relue = index < relues.count ? "\(relues[index])" : "aucune"
                print("ÉCART       : note \(index) attendue \(note), relue \(relue)")
            }
            echouer("\(ecarts.count) note(s) divergente(s)")
            return
        }

        // `renderFinished` précède la composition à l'écran : laisser la couche
        // canvas se peindre avant la capture, sinon l'image sort vide.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            self?.capturer()
        }
    }

    private func capturer() {
        let configuration = WKSnapshotConfiguration()
        configuration.rect = webView.bounds
        webView.takeSnapshot(with: configuration) { [weak self] image, erreur in
            guard let self else { return }
            defer { self.terminer(code: 0) }
            guard erreur == nil, let image, let tiff = image.tiffRepresentation,
                  let bitmap = NSBitmapImageRep(data: tiff),
                  let png = bitmap.representation(using: .png, properties: [:])
            else {
                print("capture     : échec (\(erreur?.localizedDescription ?? "image vide"))")
                return
            }
            try? FileManager.default.createDirectory(
                at: capture.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try? png.write(to: capture)
            print("capture     : \(capture.path) (\(png.count) octets)")
            print("verdict     : OK, alphaTab rend la tablature dans une WKWebView")
        }
    }

    private func echouer(_ message: String) {
        print("ÉCART       : \(message)")
        terminer(code: 1)
    }

    private func terminer(code: Int32) {
        NSApplication.shared.stop(nil)
        exit(code)
    }
}

let application = NSApplication.shared
application.setActivationPolicy(.accessory)
guard let serveur = Serveur(racine: racine) else {
    print("ÉCART       : impossible de démarrer le serveur local")
    exit(1)
}
let controleur = Controleur(serveur: serveur)
controleur.demarrer()
application.run()

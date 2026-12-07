import PDFKit
import SwiftUI
import WebKit

/// PDF affiché avec PDFKit : `partition.pdf` quand il existe, sinon
/// `tablature.pdf` en repli de la tablature native.
struct PDFFileView: UIViewRepresentable {
    let url: URL

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
        view.backgroundColor = .secondarySystemBackground
        view.document = PDFDocument(url: url)
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {
        if view.document?.documentURL != url {
            view.document = PDFDocument(url: url)
        }
    }
}

/// Partition SVG (repli quand il n'y a pas de `partition.pdf`) dans une
/// WKWebView, mise à l'échelle de la largeur avec défilement vertical.
struct SVGFileView: UIViewRepresentable {
    let url: URL

    func makeUIView(context: Context) -> WKWebView {
        let view = WKWebView(frame: .zero, configuration: WKWebViewConfiguration())
        view.isOpaque = false
        view.backgroundColor = .secondarySystemBackground
        view.scrollView.backgroundColor = .secondarySystemBackground
        load(url, in: view)
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        if view.url?.standardizedFileURL != url.standardizedFileURL {
            load(url, in: view)
        }
    }

    private func load(_ url: URL, in view: WKWebView) {
        let directory = url.deletingLastPathComponent()
        let name = url.lastPathComponent
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "\"", with: "&quot;")
        let html = """
        <!doctype html>
        <html>
        <head>
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <style>
        html, body { margin: 0; padding: 0; background: transparent; }
        img { display: block; width: 100%; height: auto; }
        </style>
        </head>
        <body><img src="\(name)" alt="partition"></body>
        </html>
        """
        view.loadHTMLString(html, baseURL: directory)
    }
}

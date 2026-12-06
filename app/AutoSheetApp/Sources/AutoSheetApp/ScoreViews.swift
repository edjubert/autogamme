import SwiftUI
import PDFKit
import WebKit

/// Affiche le SVG Verovio de la partition dans une WKWebView.
struct ScoreWebView: View {
    let url: URL

    var body: some View {
        WKWebViewWrapper(url: url)
    }
}

private struct WKWebViewWrapper: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> WKWebView {
        let webView = WKWebView(frame: .zero)
        webView.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        return webView
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {}
}

/// Tablature PDF (rendu reportlab côté moteur), affichée via PDFKit.
struct TabPDFView: View {
    let url: URL

    var body: some View {
        PDFViewWrapper(url: url)
    }
}

private struct PDFViewWrapper: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.document = PDFDocument(url: url)
        view.autoScales = true
        return view
    }

    func updateNSView(_ nsView: PDFView, context: Context) {}
}

/// Tablature ASCII avec surlignage de la case courante (curseur de lecture).
struct TabScoreView: View {
    let text: String
    let cellMs: Double
    let cursorCell: Int

    private let cellWidth = 3
    private let cellsPerLine = 48

    var body: some View {
        ScrollView {
            Text(attributedText)
                .font(.system(size: 13, design: .monospaced))
                .padding()
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var attributedText: AttributedString {
        var result = AttributedString("")
        var chunkCounter = 0
        for rawLine in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(rawLine)
            var lineAttr = AttributedString(line + "\n")
            if line.hasPrefix("#") {
                result.append(lineAttr)
                continue
            }
            if line.hasPrefix(" |") {
                chunkCounter += 1
            } else if line.count > 1, line[line.index(line.startIndex, offsetBy: 1)] == "|" {
                chunkCounter = 0
            }
            // Le label fait 2 caractères ("e|" ou " |"), puis des cases de cellWidth caractères.
            var start = 2
            var position = 0
            while start < line.count {
                let end = min(start + cellWidth, line.count)
                let cellIndex = chunkCounter * cellsPerLine + position
                if cellIndex == cursorCell {
                    let range = lineAttr.range(of: String(line[line.index(line.startIndex, offsetBy: start)..<line.index(line.startIndex, offsetBy: end)]))
                    if let range {
                        lineAttr[range].backgroundColor = .yellow.opacity(0.6)
                    }
                }
                start = end
                position += 1
            }
            result.append(lineAttr)
        }
        return result
    }
}

import PDFKit
import SwiftUI
import WebKit

/// Affiche le SVG Verovio de la partition dans une WKWebView.
struct ScoreWebView: View {
    let url: URL
    @State private var loadFailed = false

    var body: some View {
        if loadFailed {
            Text("Impossible de lire la partition SVG.")
                .foregroundStyle(.secondary)
        } else {
            WKWebViewWrapper(url: url) {
                loadFailed = true
            }
        }
    }
}

private struct WKWebViewWrapper: NSViewRepresentable {
    let url: URL
    let onFailure: () -> Void

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        let coordinator = context.coordinator
        coordinator.onFailure = onFailure
        guard coordinator.loadedURL != url else { return }
        coordinator.loadedURL = url
        coordinator.navigation = webView.loadFileURL(url, allowingReadAccessTo: url)
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    static func dismantleNSView(_ webView: WKWebView, coordinator: Coordinator) {
        webView.navigationDelegate = nil
        webView.stopLoading()
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var loadedURL: URL?
        var navigation: WKNavigation?
        var onFailure: (() -> Void)?

        func webView(
            _ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            let isScore = action.request.url?.standardizedFileURL == loadedURL?.standardizedFileURL
            decisionHandler(isScore ? .allow : .cancel)
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            if let navigation, self.navigation === navigation {
                onFailure?()
            }
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            self.webView(webView, didFail: navigation, withError: error)
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            onFailure?()
        }
    }
}

/// Tablature PDF rendue par ReportLab avec un curseur visible à l'écran.
struct TabPDFView: NSViewRepresentable {
    let document: PDFDocument
    let cursorCell: Int?

    func makeNSView(context: Context) -> PDFView {
        PDFView()
    }

    func updateNSView(_ view: PDFView, context: Context) {
        let coordinator = context.coordinator
        if view.document !== document {
            coordinator.clearCursor()
            view.document = document
            view.autoScales = true
        }
        coordinator.showCursor(cursorCell, in: view, document: document)
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    static func dismantleNSView(_ view: PDFView, coordinator: Coordinator) {
        coordinator.clearCursor()
    }

    @MainActor
    final class Coordinator {
        private var cursor: (page: PDFPage, annotation: PDFAnnotation)?
        private var currentCell: Int?
        private var currentSystem: Int?

        func clearCursor() {
            removeAnnotation()
            currentCell = nil
            currentSystem = nil
        }

        private func removeAnnotation() {
            if let cursor {
                cursor.page.removeAnnotation(cursor.annotation)
                self.cursor = nil
            }
        }

        func showCursor(_ cell: Int?, in view: PDFView, document: PDFDocument) {
            guard cell != currentCell else { return }
            removeAnnotation()
            currentCell = cell
            guard let cell, let firstPage = document.page(at: 0) else {
                currentSystem = nil
                return
            }

            // Mesures en points utilisées par src/auto_sheet/tab_pdf.py.
            let cellsPerSystem = 16
            let margin: CGFloat = 40
            let labelWidth: CGFloat = 16
            let linesHeight: CGFloat = 5 * 14
            let systemHeight = linesHeight + 26
            let firstPageHeight = firstPage.bounds(for: .mediaBox).height
            guard let rows = Int(exactly: ((firstPageHeight - 2 * margin - 40) / systemHeight).rounded(.down)) else {
                return
            }
            let systemsPerPage = max(1, rows)
            let system = cell / cellsPerSystem
            guard let page = document.page(at: system / systemsPerPage) else { return }

            let bounds = page.bounds(for: .mediaBox)
            let gridWidth = bounds.width - 2 * margin - labelWidth
            guard gridWidth.isFinite, gridWidth > 0, bounds.maxY.isFinite else { return }
            let cellWidth = gridWidth / CGFloat(cellsPerSystem)
            let gridX = bounds.minX + margin + labelWidth
            let top = bounds.maxY - margin - 34 - CGFloat(system % systemsPerPage) * systemHeight
            let rect = CGRect(
                x: gridX + CGFloat(cell % cellsPerSystem) * cellWidth,
                y: top - linesHeight - 4,
                width: cellWidth,
                height: linesHeight + 8
            )
            let annotation = PDFAnnotation(bounds: rect, forType: .square, withProperties: nil)
            annotation.color = .clear
            annotation.interiorColor = NSColor.systemYellow.withAlphaComponent(0.3)
            annotation.shouldPrint = false
            page.addAnnotation(annotation)
            cursor = (page, annotation)

            if system != currentSystem {
                view.go(to: CGRect(x: gridX, y: rect.minY, width: gridWidth, height: rect.height), on: page)
                currentSystem = system
            }
        }
    }
}

/// Regroupe en systèmes les lignes ASCII produites par le CLI, y compris les continuations «  | ».
struct Tablature {
    struct System: Identifiable {
        let firstCell: Int
        let cellCount: Int
        let rows: [String]
        var id: Int { firstCell }
    }

    static let cellWidth = 3
    private static let strings: [Character] = ["e", "B", "G", "D", "A", "E"]

    let headings: [String]
    let systems: [System]
    let cellCount: Int

    init(text: String) {
        var headings: [String] = []
        var chunks: [Character: [Substring]] = [:]
        var lastString: Character?
        for line in text.split(whereSeparator: \.isNewline) {
            let prefix = line.prefix(2)
            if let string = prefix.first, prefix.count == 2, prefix.last == "|",
               Self.strings.contains(string) {
                lastString = string
            } else if prefix != " |" {
                headings.append(String(line))
                lastString = nil
            }
            if let lastString {
                chunks[lastString, default: []].append(line.dropFirst(2))
            }
        }
        var firstCell = 0
        var systems: [System] = []
        for index in 0..<(chunks.values.map(\.count).max() ?? 0) {
            let rows = Self.strings.compactMap { string -> String? in
                guard let parts = chunks[string], parts.indices.contains(index) else { return nil }
                return "\(string)|\(parts[index])"
            }
            let count = ((rows.map(\.count).max() ?? 2) - 2) / Self.cellWidth
            if count > 0 {
                systems.append(System(firstCell: firstCell, cellCount: count, rows: rows))
                firstCell += count
            }
        }
        self.headings = headings
        self.systems = systems
        cellCount = firstCell
    }

    func system(for cursorCell: Int?) -> Int? {
        guard let cursorCell, cursorCell >= 0, cursorCell < cellCount else { return nil }
        return systems.last(where: { $0.firstCell <= cursorCell })?.id
    }
}

struct TabScoreView: View {
    let tablature: Tablature
    let cursorCell: Int?

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView([.horizontal, .vertical]) {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(tablature.headings.indices, id: \.self) { index in
                        Text(tablature.headings[index])
                            .foregroundStyle(.secondary)
                    }
                    ForEach(tablature.systems) { system in
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(system.rows, id: \.self) { row in
                                Text(highlighted(row, in: system))
                            }
                        }
                        .id(system.id)
                    }
                }
                .font(.system(size: 13, design: .monospaced))
                .fixedSize(horizontal: true, vertical: true)
                .padding()
            }
            .onChange(of: tablature.system(for: cursorCell), initial: true) { previous, system in
                if let system {
                    if previous != system || system > 0 {
                        proxy.scrollTo(system, anchor: .topLeading)
                    }
                }
            }
        }
    }

    private func highlighted(_ row: String, in system: Tablature.System) -> AttributedString {
        var text = AttributedString(row)
        guard let cursorCell, cursorCell >= system.firstCell,
              cursorCell < system.firstCell + system.cellCount else { return text }
        let offset = 2 + (cursorCell - system.firstCell) * Tablature.cellWidth
        guard let start = text.characters.index(text.startIndex, offsetBy: offset, limitedBy: text.endIndex),
              let end = text.characters.index(start, offsetBy: Tablature.cellWidth, limitedBy: text.endIndex) else {
            return text
        }
        text[start..<end][AttributeScopes.SwiftUIAttributes.BackgroundColorAttribute.self] = .yellow.opacity(0.55)
        return text
    }
}

import Foundation
import UIKit

/// Données servies par le serveur de test de l'interface : manifeste, PDF,
/// MIDI et WAV valides, sans dépendre d'un dossier de génération réel.
enum UITestData {
    static let title = "Essai UI"
    static let token = "3F2504E0-4F89-11D3-9A0C-0305E82C3301"

    static let fileNames = [
        "audio": "audio.wav",
        "midi": "transcription.mid",
        "musicxml": "partition.musicxml",
        "tab": "tablature.tab",
        "tabPdf": "tablature.pdf",
        "tabJson": "tablature.json",
        "svg": "partition.svg",
    ]

    static func manifestJSON() throws -> Data {
        let payload: [String: Any] = [
            "source": "test",
            "title": title,
            "createdAt": "2026-01-02T03:04:05+00:00",
            "files": fileNames,
            "cellMs": 120,
            "noteCount": 42,
            "bpm": 96,
        ]
        return try JSONSerialization.data(withJSONObject: payload)
    }

    static func routes() throws -> [TestHTTPServer.Route] {
        [
            .init(path: "/manifest.json", data: try manifestJSON(), contentType: "application/json"),
            .init(path: "/files/audio.wav", data: wavData()),
            .init(path: "/files/transcription.mid", data: midiData()),
            .init(path: "/files/partition.musicxml", data: Data("<score-partwise/>".utf8)),
            .init(path: "/files/tablature.tab", data: Data("e|--0--|".utf8)),
            .init(path: "/files/tablature.pdf", data: pdfData(), contentType: "application/pdf"),
            .init(path: "/files/tablature.json", data: tabDocumentData(), contentType: "application/json"),
            .init(path: "/files/partition.svg", data: svgData(), contentType: "image/svg+xml"),
        ]
    }

    struct DirectoryFixture {
        let title: String
        let routes: [TestHTTPServer.Route]
    }

    enum FixtureError: Error {
        case invalidManifest
    }

    /// Sert un dossier de génération réel (lu par le même manifeste que le CLI),
    /// pour rejouer le parcours sur des fichiers de production.
    static func fixture(fromDirectory directory: URL) throws -> DirectoryFixture {
        let manifestURL = directory.appendingPathComponent("manifest.json")
        let manifestData = try Data(contentsOf: manifestURL)
        guard let object = try JSONSerialization.jsonObject(with: manifestData) as? [String: Any],
              let title = object["title"] as? String,
              let files = object["files"] as? [String: Any] else {
            throw FixtureError.invalidManifest
        }
        var routes = [
            TestHTTPServer.Route(path: "/manifest.json", data: manifestData, contentType: "application/json"),
        ]
        for case let name as String in files.values {
            let data = try Data(contentsOf: directory.appendingPathComponent(name))
            routes.append(.init(path: "/files/\(name)", data: data, contentType: contentType(for: name)))
        }
        return DirectoryFixture(title: title, routes: routes)
    }

    static func contentType(for name: String) -> String {
        switch (name as NSString).pathExtension.lowercased() {
        case "pdf": return "application/pdf"
        case "svg": return "image/svg+xml"
        case "json": return "application/json"
        case "wav": return "audio/wav"
        case "mid": return "audio/midi"
        default: return "application/octet-stream"
        }
    }

    /// PDF d'une page avec un titre lisible.
    static func pdfData() -> Data {
        let bounds = CGRect(x: 0, y: 0, width: 320, height: 220)
        let renderer = UIGraphicsPDFRenderer(bounds: bounds)
        return renderer.pdfData { context in
            context.beginPage()
            let attributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 18),
            ]
            "Tablature de test".draw(at: CGPoint(x: 24, y: 96), withAttributes: attributes)
        }
    }

    static func svgData() -> Data {
        let svg = """
        <svg xmlns="http://www.w3.org/2000/svg" width="320" height="200">
        <rect width="320" height="200" fill="#ffffff"/>
        <text x="20" y="100" font-size="16">Partition de test</text>
        </svg>
        """
        return Data(svg.utf8)
    }

    /// Document de tablature de test : cinq mesures, une note tous les deux
    /// demi-temps, deux harmoniques et quelques frettes à deux chiffres.
    static func tabDocumentData() -> Data {
        var notes: [[String: Any]] = []
        for index in 0..<40 {
            notes.append([
                "cell": index * 2,
                "string": index % 6,
                "fret": (index * 5) % 13,
                "harmonic": index % 17 == 0,
            ])
        }
        let payload: [String: Any] = [
            "tuning": [40, 45, 50, 55, 59, 64],
            "beatsPerBar": 4,
            "cellMs": 120.0,
            "notes": notes,
        ]
        return (try? JSONSerialization.data(withJSONObject: payload)) ?? Data()
    }

    /// WAV PCM 8 bits mono, un demi-seconde de silence.
    static func wavData(seconds: Double = 0.5, sampleRate: Int = 8_000) -> Data {
        let sampleCount = Int(Double(sampleRate) * seconds)
        var data = Data()

        func append32(_ value: Int) {
            withUnsafeBytes(of: UInt32(value).littleEndian) { data.append(contentsOf: $0) }
        }
        func append16(_ value: Int) {
            withUnsafeBytes(of: UInt16(value).littleEndian) { data.append(contentsOf: $0) }
        }

        data.append(contentsOf: Array("RIFF".utf8))
        append32(36 + sampleCount)
        data.append(contentsOf: Array("WAVEfmt ".utf8))
        append32(16)
        append16(1)
        append16(1)
        append32(sampleRate)
        append32(sampleRate)
        append16(1)
        append16(8)
        data.append(contentsOf: Array("data".utf8))
        append32(sampleCount)
        data.append(Data(repeating: 128, count: sampleCount))
        return data
    }

    /// MIDI minimal : en-tête et une piste vide.
    static func midiData() -> Data {
        var data = Data("MThd".utf8)
        data.append(contentsOf: [0, 0, 0, 6, 0, 0, 0, 1, 0, 96])
        data.append(contentsOf: Array("MTrk".utf8))
        data.append(contentsOf: [0, 0, 0, 4, 0, 0xFF, 0x2F, 0x00])
        return data
    }
}

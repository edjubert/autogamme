import Foundation

enum EngineError: LocalizedError {
    case engineNotFound(String)
    case processFailed(Int32, String)

    var errorDescription: String? {
        switch self {
        case .engineNotFound(let path):
            return "Moteur introuvable à \(path). Vérifie le chemin dans Réglages."
        case .processFailed(let code, let output):
            let tail = output.split(separator: "\n").suffix(5).joined(separator: "\n")
            return "Le moteur a échoué (code \(code)).\n\(tail)"
        }
    }
}

/// Pont vers le CLI Python auto_sheet, appelé en sous-processus.
enum EngineBridge {
    static func generate(
        enginePath: String,
        source: String,
        outDir: URL,
        completion: @escaping (Result<URL, EngineError>) -> Void
    ) {
        guard FileManager.default.isExecutableFile(atPath: enginePath) else {
            completion(.failure(.engineNotFound(enginePath)))
            return
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: enginePath)
        process.arguments = [source, "--out", outDir.path]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        process.terminationHandler = { proc in
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            let output = String(data: data, encoding: .utf8) ?? ""
            let manifest = outDir.appendingPathComponent("manifest.json")
            DispatchQueue.main.async {
                if proc.terminationStatus == 0, FileManager.default.fileExists(atPath: manifest.path) {
                    completion(.success(outDir))
                } else {
                    completion(.failure(.processFailed(proc.terminationStatus, output)))
                }
            }
        }
        do {
            try process.run()
        } catch {
            completion(.failure(.processFailed(-1, String(describing: error))))
        }
    }
}

import Foundation

enum EngineError: LocalizedError {
    case engineNotFound(String)
    case launchFailed(Error)
    case processFailed(Process.TerminationReason, Int32, String)

    var errorDescription: String? {
        switch self {
        case .engineNotFound(let path):
            if path.isEmpty {
                return "Renseigne le chemin du moteur dans Réglages."
            }
            return "Moteur introuvable à \(path). Vérifie le chemin dans Réglages."
        case .launchFailed(let error):
            return "Impossible de lancer le moteur. \(error.localizedDescription)"
        case .processFailed(let reason, let code, let output):
            let status = reason == .exit ? "code \(code)" : "signal \(code)"
            let tail = output.split(whereSeparator: \.isNewline).suffix(5).joined(separator: "\n")
            let message = "Le moteur a échoué (\(status))."
            return tail.isEmpty ? message : "\(message)\n\(tail)"
        }
    }
}

/// Pont vers le CLI Python auto_sheet, appelé en sous-processus.
enum EngineBridge {
    static func generate(enginePath: String, source: String, outDir: URL) async throws {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(with: Result {
                    try run(enginePath: enginePath, source: source, outDir: outDir)
                })
            }
        }
    }

    private static func run(enginePath: String, source: String, outDir: URL) throws {
        let path = (enginePath as NSString).expandingTildeInPath
        guard !path.isEmpty, FileManager.default.isExecutableFile(atPath: path) else {
            throw EngineError.engineNotFound(path)
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = ["--out", outDir.path, "--", source]
        var environment = ProcessInfo.processInfo.environment
        var pathEntries = ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin"]
        if let inheritedPath = environment["PATH"], !inheritedPath.isEmpty {
            pathEntries.append(inheritedPath)
        }
        environment["PATH"] = pathEntries.joined(separator: ":")
        process.environment = environment

        let pipe = Pipe()
        let reader = pipe.fileHandleForReading
        defer {
            try? reader.close()
            try? pipe.fileHandleForWriting.close()
        }
        process.standardOutput = pipe
        process.standardError = pipe
        do {
            try process.run()
        } catch {
            throw EngineError.launchFailed(error)
        }

        // Il faut vider le pipe pendant l'exécution pour éviter de bloquer le moteur.
        let tailLimit = 16 * 1024
        var tail = Data()
        do {
            while let chunk = try reader.read(upToCount: tailLimit), !chunk.isEmpty {
                tail.append(chunk)
                if tail.count > tailLimit {
                    tail.removeFirst(tail.count - tailLimit)
                }
            }
        } catch {
            try? reader.close()
            process.waitUntilExit()
            throw error
        }
        process.waitUntilExit()
        guard process.terminationReason == .exit, process.terminationStatus == 0 else {
            throw EngineError.processFailed(
                process.terminationReason, process.terminationStatus, String(decoding: tail, as: UTF8.self)
            )
        }
    }
}

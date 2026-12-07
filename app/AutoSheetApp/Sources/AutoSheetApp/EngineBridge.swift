import Foundation

enum EngineError: LocalizedError {
    case engineNotFound(String)
    case launchFailed(Error)
    case processFailed(Process.TerminationReason, Int32, String)
    case archiveMissing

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
        case .archiveMissing:
            return "Le moteur n’a pas produit l’archive .autosheet."
        }
    }
}

/// Pont vers le CLI Python auto_sheet, appelé en sous-processus.
enum EngineBridge {
    /// Génère une nouvelle transcription, avec l'accordage demandé si fourni.
    static func generate(
        enginePath: String,
        source: String,
        outDir: URL,
        tuning: [Int]? = nil,
        title: String? = nil,
        chapter: Int? = nil
    ) async throws {
        var arguments = ["--out", outDir.path]
        if let title, !title.isEmpty {
            arguments.append(contentsOf: ["--title", title])
        }
        appendTuning(tuning, to: &arguments)
        if let chapter {
            arguments.append(contentsOf: ["--chapter", String(chapter)])
        }
        arguments.append(contentsOf: ["--", source])
        try await run(enginePath: enginePath, arguments: arguments)
    }

    /// Recalcule tablature, partition et MIDI de lecture avec un nouvel accordage,
    /// sans re-télécharger ni re-transcrire.
    static func rerender(
        enginePath: String,
        directory: URL,
        tuning: [Int]
    ) async throws {
        var arguments = ["--rerender", directory.path]
        appendTuning(tuning, to: &arguments)
        try await run(enginePath: enginePath, arguments: arguments)
    }

    /// Régénère tablature, PDF et MIDI de lecture depuis tablature.json.
    static func renderTab(enginePath: String, directory: URL) async throws {
        try await run(enginePath: enginePath, arguments: ["--render-tab", directory.path])
    }

    /// Archive `.autosheet` d'une génération, pour le partage natif.
    static func bundle(enginePath: String, directory: URL, out: URL) async throws {
        try await run(
            enginePath: enginePath,
            arguments: ["--bundle", directory.path, "--bundle-out", out.path]
        )
    }

    /// Écrit un fichier Guitar Pro 5 lisible depuis tablature.json et
    /// manifest.json. Le CLI imprime le chemin écrit, que l'appelant connaît
    /// déjà : c'est `destination`.
    static func exportGuitarPro(enginePath: String, directory: URL, destination: URL) async throws {
        try await run(
            enginePath: enginePath,
            arguments: GuitarProExport.arguments(generationDirectory: directory, destination: destination)
        )
    }

    /// Liste les chapitres d'une URL via `--chapters --thumbnails`, avec le
    /// chemin des vignettes JPEG écrites dans `thumbnailsDir`. Toute erreur de
    /// lancement, de sortie ou de décodage donne une liste vide : l'appelant
    /// garde alors le comportement « tout le morceau ».
    static func chapters(enginePath: String, url: String, thumbnailsDir: URL) async -> [Chapter] {
        do {
            let data = try await capture(
                enginePath: enginePath,
                arguments: ["--chapters", url, "--thumbnails", thumbnailsDir.path]
            )
            return try JSONDecoder().decode([Chapter].self, from: data)
        } catch {
            return []
        }
    }

    /// Dossier de cache des vignettes d'une URL, sous le dossier de données de
    /// l'app : une empreinte stable par URL pour réutiliser les JPEG d'une
    /// ouverture de la feuille à l'autre.
    static func thumbnailsDirectory(for source: String, root: URL) -> URL {
        root.appendingPathComponent("thumbnails", isDirectory: true)
            .appendingPathComponent(urlHash(source), isDirectory: true)
    }

    /// Empreinte FNV-1a 64 bits de l'URL. `hashValue` change à chaque
    /// lancement : le nom du dossier de cache doit survivre aux redémarrages.
    static func urlHash(_ source: String) -> String {
        var value: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in source.utf8 {
            value = (value ^ UInt64(byte)) &* 0x0000_0100_0000_01b3
        }
        return String(format: "%016llx", value)
    }

    private static func appendTuning(_ tuning: [Int]?, to arguments: inout [String]) {
        guard let tuning, tuning.count == 6 else { return }
        arguments.append(contentsOf: ["--tuning", tuning.map(String.init).joined(separator: ",")])
    }

    private static func run(enginePath: String, arguments: [String]) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(with: Result {
                    try runSync(enginePath: enginePath, arguments: arguments)
                })
            }
        }
    }

    /// Comme `run`, mais retourne la sortie standard brute au lieu de la mêler
    /// aux erreurs : `--chapters` écrit du JSON qui doit rester intact.
    private static func capture(enginePath: String, arguments: [String]) async throws -> Data {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data, Error>) in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(with: Result {
                    try captureSync(enginePath: enginePath, arguments: arguments)
                })
            }
        }
    }

    private static func makeProcess(enginePath: String, arguments: [String]) throws -> Process {
        let path = (enginePath as NSString).expandingTildeInPath
        guard !path.isEmpty, FileManager.default.isExecutableFile(atPath: path) else {
            throw EngineError.engineNotFound(path)
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        var environment = ProcessInfo.processInfo.environment
        var pathEntries = ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin"]
        if let inheritedPath = environment["PATH"], !inheritedPath.isEmpty {
            pathEntries.append(inheritedPath)
        }
        environment["PATH"] = pathEntries.joined(separator: ":")
        process.environment = environment
        return process
    }

    private static func runSync(enginePath: String, arguments: [String]) throws {
        let process = try makeProcess(enginePath: enginePath, arguments: arguments)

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

    private static func captureSync(enginePath: String, arguments: [String]) throws -> Data {
        let process = try makeProcess(enginePath: enginePath, arguments: arguments)

        let pipe = Pipe()
        let reader = pipe.fileHandleForReading
        defer {
            try? reader.close()
            try? pipe.fileHandleForWriting.close()
        }
        process.standardOutput = pipe
        // La sortie standard est décodée telle quelle : les diagnostics partent
        // vers le vide plutôt que de se mêler au JSON.
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            throw EngineError.launchFailed(error)
        }

        var output = Data()
        do {
            while let chunk = try reader.read(upToCount: 64 * 1024), !chunk.isEmpty {
                output.append(chunk)
            }
        } catch {
            try? reader.close()
            process.waitUntilExit()
            throw error
        }
        process.waitUntilExit()
        guard process.terminationReason == .exit, process.terminationStatus == 0 else {
            throw EngineError.processFailed(process.terminationReason, process.terminationStatus, "")
        }
        return output
    }
}

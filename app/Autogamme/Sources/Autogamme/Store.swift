import AutogammeCore
import Combine
import Foundation

@MainActor
final class Store: ObservableObject {
    @Published private(set) var generations: [Generation] = []
    @Published private(set) var tunings: [Tuning] = [Tunings.standard]
    @Published private(set) var settings: Settings
    @Published private(set) var selectedSidebar: SidebarItem = .tuner
    @Published var detailGeneration: Generation?
    @Published var pendingTuningId: String?
    @Published var searchSource = "" {
        didSet {
            if searchSource != oldValue {
                resetChapters()
            }
        }
    }
    @Published private(set) var chapters: [Chapter] = []
    @Published private(set) var isLoadingChapters = false
    /// Chapitres retenus pour la prochaine génération.
    @Published var chapterSelection = ChapterSelection()
    @Published private(set) var isGenerating = false
    @Published private(set) var generationProgress: GenerationProgress?
    @Published private(set) var generationError: String?
    @Published private(set) var isRerendering = false
    @Published private(set) var tuningError: String?
    @Published var storageError: String?

    private let rootDir: URL
    private let generationsRoot: URL
    private let historyURL: URL
    private let tuningsURL: URL
    private let settingsURL: URL
    private var filesToPreserve: Set<URL> = []

    /// Racine des données de l'app.
    nonisolated static func defaultRoot() -> URL {
        rootDirectory(in: URL.applicationSupportDirectory)
    }

    /// Calcule la racine sous `support`. Reprend l'ancien dossier `auto_sheet`
    /// s'il existe et que le nouveau n'a pas encore été créé.
    nonisolated static func rootDirectory(
        in support: URL,
        fileManager: FileManager = .default
    ) -> URL {
        let root = support.appendingPathComponent("Autogamme", isDirectory: true)
        let legacy = support.appendingPathComponent("auto_sheet", isDirectory: true)
        if !fileManager.fileExists(atPath: root.path),
           fileManager.fileExists(atPath: legacy.path) {
            try? fileManager.moveItem(at: legacy, to: root)
        }
        return root
    }

    init(rootDir: URL = Store.defaultRoot()) {
        self.rootDir = rootDir
        generationsRoot = rootDir.appendingPathComponent("generations", isDirectory: true)
        historyURL = rootDir.appendingPathComponent("history.json")
        tuningsURL = rootDir.appendingPathComponent("tunings.json")
        settingsURL = rootDir.appendingPathComponent("settings.json")
        settings = Settings(enginePath: "", defaultTuningId: Tunings.standard.id)
        load()
    }

    /// Cherche le CLI depuis le dossier courant et depuis l'exécutable de l'app.
    private static func findEnginePath() -> String {
        let workingDirectory = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
        let appDirectory = Bundle.main.executableURL?.deletingLastPathComponent()
        // Le CLI Rust est préféré au moteur Python quand il est compilé.
        let relativeCandidates = [
            "rust/target/release/autogamme",
            "rust/target/debug/autogamme",
            ".venv311/bin/autogamme",
        ]
        for start in [workingDirectory, appDirectory].compactMap({ $0 }) {
            var dir = start.standardizedFileURL
            while true {
                for relative in relativeCandidates {
                    let candidate = dir.appendingPathComponent(relative)
                    if FileManager.default.isExecutableFile(atPath: candidate.path) {
                        return candidate.path
                    }
                }
                let parent = dir.deletingLastPathComponent()
                // deletingLastPathComponent() sur "/" renvoie "/.." : on compare
                // les longueurs pour garantir la terminaison.
                guard parent.path.count < dir.path.count else { break }
                dir = parent
            }
        }
        return ""
    }

    private static func isFileName(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." && !name.contains("/") && !name.contains("\0")
    }

    private func generationsDir(for dirName: String) -> URL {
        generationsRoot.appendingPathComponent(dirName, isDirectory: true)
    }

    func file(_ generation: Generation, _ name: String) -> URL {
        generationsDir(for: generation.dirName).appendingPathComponent(name)
    }

    /// Dossier d'une génération : manifeste et fichiers partagés avec l'iPhone.
    func directory(_ generation: Generation) -> URL {
        generationsDir(for: generation.dirName)
    }

    /// Moteur CLI à appeler : chemin des réglages, sinon celui détecté au
    /// lancement pour les exports et les regénérations ponctuelles.
    var engineExecutablePath: String {
        settings.enginePath.isEmpty ? Self.findEnginePath() : settings.enginePath
    }

    func selectSidebar(_ item: SidebarItem) {
        selectedSidebar = item
        detailGeneration = nil
    }

    private func load() {
        if let data = read(historyURL) {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            // Prend aussi en charge les historiques à dates JSON numériques.
            let history = (try? decoder.decode([Generation].self, from: data))
                ?? (try? JSONDecoder().decode([Generation].self, from: data))
            if let history {
                generations = history.filter {
                    Self.isFileName($0.dirName) && $0.manifest.files.names.allSatisfy(Self.isFileName)
                }
                if generations.count != history.count {
                    reportReadError("Des entrées de l’historique contiennent des chemins de fichiers invalides.", at: historyURL)
                }
            } else {
                reportReadError("Impossible de décoder \(historyURL.lastPathComponent).", at: historyURL)
            }
        }
        if let decoded: [Tuning] = loadJSON(tuningsURL) {
            let valid = decoded.filter {
                !$0.id.isEmpty && $0.stringPitches.count == 6 && $0.stringPitches.allSatisfy { (0...127).contains($0) }
            }
            var ids = Set([Tunings.standard.id])
            tunings += valid.filter { ids.insert($0.id).inserted }
            if valid.count != decoded.count {
                reportReadError("Des accordages enregistrés contiennent des notes invalides.", at: tuningsURL)
            }
        }
        if let decoded: Settings = loadJSON(settingsURL) {
            settings = decoded
            // Un chemin enregistré avant le renommage pointe vers un binaire
            // qui n'existe plus : on le laisse se recalculer juste après.
            if settings.enginePath.contains("auto_sheet") || settings.enginePath.contains("auto-sheet") {
                settings.enginePath = ""
            }
        }
        refreshManifests()
        if settings.enginePath.isEmpty {
            settings.enginePath = Self.findEnginePath()
            if !settings.enginePath.isEmpty {
                try? writeJSON(settings, to: settingsURL)
            }
        }
        if !tunings.contains(where: { $0.id == settings.defaultTuningId }) {
            settings.defaultTuningId = Tunings.standard.id
        }
    }

    private func read(_ url: URL) -> Data? {
        do {
            return try Data(contentsOf: url)
        } catch let error as CocoaError where Self.isMissingFile(error) {
            return nil
        } catch {
            reportReadError("Impossible de lire \(url.lastPathComponent). \(error.localizedDescription)", at: url)
            return nil
        }
    }

    private func loadJSON<Value: Decodable>(_ url: URL) -> Value? {
        guard let data = read(url) else { return nil }
        do {
            return try JSONDecoder().decode(Value.self, from: data)
        } catch {
            reportReadError("Impossible de décoder \(url.lastPathComponent). \(error.localizedDescription)", at: url)
            return nil
        }
    }

    private func writeJSON<Value: Encodable>(_ value: Value, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(value)
        try FileManager.default.createDirectory(at: rootDir, withIntermediateDirectories: true)
        if filesToPreserve.contains(url) {
            let backup = url.appendingPathExtension("\(UUID().uuidString).bak")
            do {
                try FileManager.default.copyItem(at: url, to: backup)
            } catch let error as CocoaError where Self.isMissingFile(error) {
                // Le fichier a été retiré depuis sa lecture.
            }
            filesToPreserve.remove(url)
        }
        try data.write(to: url, options: .atomic)
    }

    private static func isMissingFile(_ error: CocoaError) -> Bool {
        error.code == .fileNoSuchFile || error.code == .fileReadNoSuchFile
    }

    private func reportReadError(_ message: String, at url: URL) {
        filesToPreserve.insert(url)
        reportStorageError(message)
    }

    private func reportStorageError(_ message: String) {
        storageError = [storageError, message].compactMap { $0 }.joined(separator: "\n")
    }

    func updateSettings(_ updated: Settings) {
        do {
            try writeJSON(updated, to: settingsURL)
            settings = updated
        } catch {
            reportStorageError("Impossible d’enregistrer les réglages. \(error.localizedDescription)")
        }
    }

    /// Dossier de cache des vignettes de l'URL saisie.
    var thumbnailsDirectory: URL {
        EngineBridge.thumbnailsDirectory(
            for: searchSource.trimmingCharacters(in: .whitespacesAndNewlines), root: rootDir
        )
    }

    /// Liste les chapitres de l'URL saisie, vignettes comprises. Un échec
    /// laisse la liste vide et un message discret : la génération du morceau
    /// entier reste disponible.
    func loadChapters() async {
        let source = searchSource.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !source.isEmpty, !isLoadingChapters else { return }
        isLoadingChapters = true
        defer { isLoadingChapters = false }
        let enginePath = settings.enginePath.isEmpty ? Self.findEnginePath() : settings.enginePath
        let thumbnailsDir = thumbnailsDirectory
        do {
            try FileManager.default.createDirectory(at: thumbnailsDir, withIntermediateDirectories: true)
        } catch {
            reportStorageError("Impossible de préparer le cache des vignettes. \(error.localizedDescription)")
        }
        let loaded = await EngineBridge.chapters(
            enginePath: enginePath, url: source, thumbnailsDir: thumbnailsDir
        )
        // L'URL a pu changer pendant l'appel : la liste ne la concernerait plus.
        guard searchSource.trimmingCharacters(in: .whitespacesAndNewlines) == source else { return }
        chapters = loaded
        chapterSelection.restrict(to: loaded.map(\.index))
    }

    /// Oublie les chapitres quand l'URL de recherche change.
    private func resetChapters() {
        chapters = []
        chapterSelection = ChapterSelection()
    }

    /// Transcrit les chapitres demandés un par un, chacun dans son dossier et
    /// avec son titre. `nil` désigne la vidéo entière. Un chapitre en échec
    /// n'arrête pas les suivants : les erreurs sont résumées à la fin.
    func generate(chapters selection: [Int?]) async {
        let source = searchSource.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !source.isEmpty, !isGenerating, !selection.isEmpty else { return }
        isGenerating = true
        generationError = nil
        defer {
            isGenerating = false
            generationProgress = nil
        }

        var created: [Generation] = []
        var failures: [String] = []
        for (offset, chapter) in selection.enumerated() {
            if selection.count > 1 {
                generationProgress = GenerationProgress(done: offset, total: selection.count)
            }
            do {
                created.append(try await generateOne(source: source, chapter: chapter))
            } catch {
                failures.append("\(label(for: chapter)) : \(error.localizedDescription)")
            }
        }

        if !created.isEmpty {
            let updated = generations + created
            do {
                try writeJSON(updated, to: historyURL)
                generations = updated
                if selectedSidebar == .search, detailGeneration == nil {
                    detailGeneration = created.first
                }
            } catch {
                reportStorageError("Impossible d’enregistrer l’historique. \(error.localizedDescription)")
            }
        }
        if !failures.isEmpty {
            let header = failures.count == 1
                ? "Une transcription a échoué."
                : "\(failures.count) chapitres sur \(selection.count) n’ont pas pu être transcrits."
            generationError = ([header] + failures).joined(separator: "\n")
        }
    }

    /// Libellé d'un chapitre dans les messages d'erreur.
    private func label(for chapter: Int?) -> String {
        guard let chapter else { return "Tout le morceau" }
        let title = chapters.first { $0.index == chapter }?.title
        guard let title, !title.isEmpty else { return "Chapitre \(chapter)" }
        return "Chapitre \(chapter) (\(title))"
    }

    /// Génère un chapitre dans son propre dossier, puis vérifie le manifeste.
    private func generateOne(source: String, chapter: Int?) async throws -> Generation {
        let id = UUID()
        let outDir = generationsDir(for: id.uuidString)
        let enginePath = settings.enginePath.isEmpty ? Self.findEnginePath() : settings.enginePath
        let tuningId = settings.defaultTuningId
        let pitches = tuning(id: tuningId).stringPitches
        let title = chapter.flatMap { index in chapters.first { $0.index == index }?.title }
        var directoryCreated = false
        do {
            try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
            directoryCreated = true
            try await EngineBridge.generate(
                enginePath: enginePath, source: source, outDir: outDir, tuning: pitches,
                title: title, chapter: chapter
            )
            let manifest = try readManifest(in: outDir)
            return Generation(
                id: id, dirName: id.uuidString, manifest: manifest, tuningId: tuningId,
                favorite: false, createdAt: Date()
            )
        } catch {
            guard directoryCreated else { throw error }
            do {
                try FileManager.default.removeItem(at: outDir)
            } catch let error as CocoaError where Self.isMissingFile(error) {
                // Le moteur a déjà supprimé le dossier.
            } catch {
                reportStorageError("Impossible de supprimer les fichiers partiels. \(error.localizedDescription)")
            }
            throw error
        }
    }

    /// Relit les manifestes depuis le disque : les rerenders externes (Python
    /// ou Rust) modifient les fichiers sans passer par l'app, et le manifeste
    /// stocké dans l'historique deviendrait obsolète (grille, cellMs, tabJson).
    func refreshManifests() {
        var updated = generations
        var changed = false
        for index in updated.indices {
            let directory = generationsDir(for: updated[index].dirName)
            guard let manifest = try? readManifest(in: directory) else { continue }
            if manifest != updated[index].manifest {
                updated[index].manifest = manifest
                changed = true
            }
        }
        guard changed else { return }
        do {
            try writeJSON(updated, to: historyURL)
            generations = updated
            if let detail = detailGeneration,
               let refreshed = updated.first(where: { $0.id == detail.id }) {
                detailGeneration = refreshed
            }
        } catch {
            reportStorageError("Impossible d’actualiser l’historique. \(error.localizedDescription)")
        }
    }

    /// Rafraîchit le manifeste d'une génération précise.
    func refreshManifest(id: UUID) {
        guard let index = generations.firstIndex(where: { $0.id == id }) else { return }
        let directory = generationsDir(for: generations[index].dirName)
        guard let manifest = try? readManifest(in: directory),
              manifest != generations[index].manifest else { return }
        updateGeneration(id) { $0.manifest = manifest }
    }

    private func readManifest(in directory: URL) throws -> Manifest {
        let manifestURL = directory.appendingPathComponent("manifest.json")
        let manifest: Manifest
        do {
            let data = try Data(contentsOf: manifestURL)
            manifest = try JSONDecoder().decode(Manifest.self, from: data)
        } catch {
            throw GenerationError.invalidManifest(error.localizedDescription)
        }
        guard manifest.files.names.allSatisfy(Self.isFileName),
              manifest.cellMs.isFinite, manifest.cellMs > 0, manifest.noteCount >= 0 else {
            throw GenerationError.invalidManifest("Des noms de fichiers ou des valeurs sont invalides.")
        }
        for name in manifest.files.requiredNames {
            let url = directory.appendingPathComponent(name)
            guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  values.isRegularFile == true, (values.fileSize ?? 0) > 0,
                  FileManager.default.isReadableFile(atPath: url.path) else {
                throw GenerationError.missingFile(name)
            }
        }
        return manifest
    }

    private func updateGeneration(_ id: UUID, change: (inout Generation) -> Void) {
        guard let index = generations.firstIndex(where: { $0.id == id }) else { return }
        var updated = generations
        change(&updated[index])
        do {
            try writeJSON(updated, to: historyURL)
            generations = updated
            if detailGeneration?.id == id {
                detailGeneration = updated[index]
            }
        } catch {
            reportStorageError("Impossible d’enregistrer l’historique. \(error.localizedDescription)")
        }
    }

    func toggleFavorite(_ id: UUID) {
        updateGeneration(id) { $0.favorite.toggle() }
    }

    func setTuning(_ tuningId: String, for id: UUID) {
        updateGeneration(id) { $0.tuningId = tuningId }
    }

    /// Charge le document de tablature éditable d'une génération.
    func tabDocument(for generation: Generation) -> TabDocument? {
        guard let name = generation.manifest.files.tabJson else { return nil }
        let url = generationsDir(for: generation.dirName).appendingPathComponent(name)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(TabDocument.self, from: data)
    }

    /// Enregistre le document édité puis régénère tablature, PDF et MIDI.
    func saveTabDocument(_ document: TabDocument, for id: UUID) async {
        guard let generation = generations.first(where: { $0.id == id }), !isRerendering else { return }
        isRerendering = true
        tuningError = nil
        defer { isRerendering = false }
        let directory = generationsDir(for: generation.dirName)
        let name = generation.manifest.files.tabJson ?? "tablature.json"
        do {
            let data = try JSONEncoder().encode(document)
            try data.write(to: directory.appendingPathComponent(name))
            let enginePath = settings.enginePath.isEmpty ? Self.findEnginePath() : settings.enginePath
            try await EngineBridge.renderTab(enginePath: enginePath, directory: directory)
            let manifest = try readManifest(in: directory)
            updateGeneration(id) { $0.manifest = manifest }
        } catch {
            tuningError = error.localizedDescription
        }
    }

    /// Relance la transcription complète depuis l'audio conservé dans la
    /// génération (ou depuis la source), en gardant le titre.
    func regenerateGeneration(id: UUID) async {
        guard let generation = generations.first(where: { $0.id == id }), !isRerendering else { return }
        isRerendering = true
        tuningError = nil
        defer { isRerendering = false }
        let enginePath = settings.enginePath.isEmpty ? Self.findEnginePath() : settings.enginePath
        let directory = generationsDir(for: generation.dirName)
        let audioURL = directory.appendingPathComponent(generation.manifest.files.audio)
        let pitches = tuning(id: generation.tuningId).stringPitches
        do {
            try await EngineBridge.generate(
                enginePath: enginePath,
                source: audioURL.path,
                outDir: directory,
                tuning: pitches,
                title: generation.manifest.title
            )
            let manifest = try readManifest(in: directory)
            updateGeneration(id) { $0.manifest = manifest }
        } catch {
            tuningError = error.localizedDescription
        }
    }

    /// Recalcule tablature, partition, rendus et MIDI de lecture avec
    /// l'accordage courant de la génération, sans re-transcrire l'audio.
    func rerenderGeneration(id: UUID) async {
        guard let generation = generations.first(where: { $0.id == id }), !isRerendering else { return }
        isRerendering = true
        tuningError = nil
        defer { isRerendering = false }
        let enginePath = settings.enginePath.isEmpty ? Self.findEnginePath() : settings.enginePath
        let pitches = tuning(id: generation.tuningId).stringPitches
        do {
            let directory = generationsDir(for: generation.dirName)
            try await EngineBridge.rerender(
                enginePath: enginePath,
                directory: directory,
                tuning: pitches
            )
            let manifest = try readManifest(in: directory)
            updateGeneration(id) { $0.manifest = manifest }
        } catch {
            tuningError = error.localizedDescription
        }
    }

    func generations(usingTuning id: String) -> [Generation] {
        generations.filter { $0.tuningId == id }
    }

    func tuning(id: String) -> Tuning {
        tunings.first { $0.id == id } ?? Tunings.standard
    }

    @discardableResult
    /// Modifie un accordage existant, en conservant son identifiant.
    func updateTuning(id: String, name: String, pitches: [Int]) {
        guard let index = tunings.firstIndex(where: { $0.id == id }) else { return }
        var updated = tunings
        updated[index] = Tuning(id: id, name: name, stringPitches: pitches)
        do {
            try writeJSON(updated, to: tuningsURL)
            tunings = updated
        } catch {
            reportStorageError("Impossible de modifier l’accordage. \(error.localizedDescription)")
        }
    }

    /// Supprime un accordage personnalisé ; les morceaux associés repassent en
    /// accordage classique. L'accordage classique n'est jamais supprimable.
    func deleteTuning(id: String) {
        guard id != Tunings.standard.id else { return }
        let affected = generations.filter { $0.tuningId == id }
        for generation in affected {
            updateGeneration(generation.id) { $0.tuningId = Tunings.standard.id }
        }
        let updated = tunings.filter { $0.id != id }
        do {
            try writeJSON(updated, to: tuningsURL)
            tunings = updated
            if settings.defaultTuningId == id {
                updateSettings(Settings(enginePath: settings.enginePath, defaultTuningId: Tunings.standard.id))
            }
        } catch {
            reportStorageError("Impossible de supprimer l’accordage. \(error.localizedDescription)")
        }
    }

    func addTuning(name: String, pitches: [Int]) -> Tuning? {
        let tuning = Tuning(id: UUID().uuidString, name: name, stringPitches: pitches)
        let updated = tunings + [tuning]
        do {
            try writeJSON(updated, to: tuningsURL)
            tunings = updated
            return tuning
        } catch {
            reportStorageError("Impossible d’enregistrer l’accordage. \(error.localizedDescription)")
            return nil
        }
    }

    func clearHistory() {
        var remaining: [Generation] = []
        for generation in generations {
            do {
                try FileManager.default.removeItem(at: generationsDir(for: generation.dirName))
            } catch let error as CocoaError where Self.isMissingFile(error) {
                continue
            } catch {
                remaining.append(generation)
                reportStorageError("Impossible de supprimer « \(generation.manifest.title) ». \(error.localizedDescription)")
            }
        }
        do {
            try writeJSON(remaining, to: historyURL)
            generations = remaining
            if let detailGeneration, !remaining.contains(where: { $0.id == detailGeneration.id }) {
                self.detailGeneration = nil
            }
        } catch {
            reportStorageError("Impossible d’enregistrer l’historique. \(error.localizedDescription)")
        }
    }
}

private enum GenerationError: LocalizedError {
    case invalidManifest(String)
    case missingFile(String)

    var errorDescription: String? {
        switch self {
        case .invalidManifest(let reason): "Manifeste absent ou invalide. \(reason)"
        case .missingFile(let name): "Fichier de génération absent, vide ou illisible : \(name)."
        }
    }
}

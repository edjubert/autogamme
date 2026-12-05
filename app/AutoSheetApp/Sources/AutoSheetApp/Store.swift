import Foundation

@MainActor
final class Store: ObservableObject {
    @Published var generations: [Generation] = []
    @Published var tunings: [Tuning] = [Tunings.standard]
    @Published var settings: Settings
    @Published var selectedSidebar: SidebarItem = .tuner
    @Published var detailGeneration: Generation?
    @Published var pendingTuningId: String?

    let rootDir: URL
    let generationsRoot: URL
    private let historyURL: URL
    private let tuningsURL: URL
    private let settingsURL: URL

    init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        rootDir = appSupport.appendingPathComponent("auto_sheet", isDirectory: true)
        generationsRoot = rootDir.appendingPathComponent("generations", isDirectory: true)
        historyURL = rootDir.appendingPathComponent("history.json")
        tuningsURL = rootDir.appendingPathComponent("tunings.json")
        settingsURL = rootDir.appendingPathComponent("settings.json")
        settings = Settings(enginePath: "", defaultTuningId: Tunings.standard.id)
        try? FileManager.default.createDirectory(at: generationsRoot, withIntermediateDirectories: true)
        load()
        if settings.enginePath.isEmpty {
            settings.enginePath = Store.findEnginePath()
            saveSettings()
        }
    }

    /// Cherche .venv311/bin/auto_sheet en remontant depuis le dossier courant.
    static func findEnginePath() -> String {
        var dir = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        for _ in 0..<8 {
            let candidate = dir.appendingPathComponent(".venv311/bin/auto_sheet")
            if FileManager.default.isExecutableFile(atPath: candidate.path) {
                return candidate.path
            }
            dir = dir.deletingLastPathComponent()
        }
        return ""
    }

    func generationsDir(for dirName: String) -> URL {
        generationsRoot.appendingPathComponent(dirName, isDirectory: true)
    }

    func generationDir(_ generation: Generation) -> URL {
        generationsDir(for: generation.dirName)
    }

    func file(_ generation: Generation, _ name: String) -> URL {
        generationDir(generation).appendingPathComponent(name)
    }

    func load() {
        if let data = try? Data(contentsOf: historyURL),
           let decoded = try? JSONDecoder().decode([Generation].self, from: data) {
            generations = decoded
        }
        if let data = try? Data(contentsOf: tuningsURL),
           let decoded = try? JSONDecoder().decode([Tuning].self, from: data),
           !decoded.isEmpty {
            tunings = decoded
        }
        if let data = try? Data(contentsOf: settingsURL),
           let decoded = try? JSONDecoder().decode(Settings.self, from: data) {
            settings = decoded
        }
    }

    func saveHistory() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(generations) {
            try? data.write(to: historyURL)
        }
    }

    func saveTunings() {
        if let data = try? JSONEncoder().encode(tunings) {
            try? data.write(to: tuningsURL)
        }
    }

    func saveSettings() {
        if let data = try? JSONEncoder().encode(settings) {
            try? data.write(to: settingsURL)
        }
    }

    /// Enregistre une génération à partir du manifest.json produit par le CLI.
    @discardableResult
    func addGeneration(dirName: String) -> Generation? {
        let manifestURL = generationsDir(for: dirName).appendingPathComponent("manifest.json")
        guard let data = try? Data(contentsOf: manifestURL),
              let manifest = try? JSONDecoder().decode(Manifest.self, from: data) else {
            return nil
        }
        let generation = Generation(
            id: UUID(),
            dirName: dirName,
            manifest: manifest,
            tuningId: settings.defaultTuningId,
            favorite: false,
            createdAt: Date()
        )
        generations.append(generation)
        saveHistory()
        detailGeneration = generation
        return generation
    }

    func toggleFavorite(_ id: UUID) {
        guard let index = generations.firstIndex(where: { $0.id == id }) else { return }
        generations[index].favorite.toggle()
        if let detail = detailGeneration, detail.id == id {
            detailGeneration = generations[index]
        }
        saveHistory()
    }

    func setTuning(_ tuningId: String, for id: UUID) {
        guard let index = generations.firstIndex(where: { $0.id == id }) else { return }
        generations[index].tuningId = tuningId
        if let detail = detailGeneration, detail.id == id {
            detailGeneration = generations[index]
        }
        saveHistory()
    }

    func generations(usingTuning id: String) -> [Generation] {
        generations.filter { $0.tuningId == id }
    }

    func tuning(id: String) -> Tuning {
        tunings.first { $0.id == id } ?? Tunings.standard
    }

    func addTuning(name: String, pitches: [Int]) {
        let tuning = Tuning(id: UUID().uuidString, name: name, stringPitches: pitches)
        tunings.append(tuning)
        saveTunings()
    }

    func clearHistory() {
        for generation in generations {
            try? FileManager.default.removeItem(at: generationsDir(for: generation.dirName))
        }
        generations.removeAll()
        detailGeneration = nil
        saveHistory()
    }
}

import AutogammeCore
import Foundation

/// Saisie des cordes d'un accordage : six notes au format `NoteName`, de la
/// plus grave à la plus aiguë (ex. `D2 A2 D3 A3 D4 F4`).
enum TuningPitches {
    static let stringCount = 6

    /// Hauteurs MIDI, ou `nil` si le nombre de cordes ou une note est invalide.
    static func parse(_ texts: [String]) -> [Int]? {
        guard texts.count == stringCount else { return nil }
        var pitches: [Int] = []
        for text in texts {
            guard let midi = NoteName.midi(from: text) else { return nil }
            pitches.append(midi)
        }
        return pitches
    }

    static func texts(from pitches: [Int]) -> [String] {
        pitches.map(NoteName.name)
    }

    /// Message de saisie : la première note refusée, s'il y en a une.
    static func validationError(_ texts: [String]) -> String? {
        guard texts.count == stringCount else {
            return "Il faut \(stringCount) cordes."
        }
        for text in texts where NoteName.midi(from: text) == nil {
            return "Note invalide : « \(text) » (format attendu : E2, A#3...)"
        }
        return nil
    }

    static func isValid(_ pitches: [Int]) -> Bool {
        pitches.count == stringCount && pitches.allSatisfy { (0...127).contains($0) }
    }
}

/// Accordages personnalisés, persistés dans `Documents/Autogamme/tunings.json`.
/// L'accordage classique est toujours présent et n'est jamais supprimable.
@MainActor
final class TuningStore: ObservableObject {
    @Published private(set) var tunings: [Tuning] = [Tunings.standard]
    @Published private(set) var errorMessage: String?

    let fileURL: URL

    init(root: URL = LibraryStore.root) {
        fileURL = root.appendingPathComponent("tunings.json")
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let loaded = Self.load(from: fileURL)
        tunings = loaded.tunings
        errorMessage = loaded.error
    }

    func tuning(id: String) -> Tuning {
        tunings.first { $0.id == id } ?? Tunings.standard
    }

    /// Ajoute un accordage et renvoie `nil` si la saisie ou l'écriture échoue.
    @discardableResult
    func add(name: String, pitches: [Int]) -> Tuning? {
        guard let name = Self.cleanedName(name), TuningPitches.isValid(pitches) else {
            errorMessage = "Accordage invalide : nom vide ou cordes incorrectes."
            return nil
        }
        let tuning = Tuning(id: UUID().uuidString, name: name, stringPitches: pitches)
        let updated = tunings + [tuning]
        guard persist(updated) else { return nil }
        tunings = updated
        return tuning
    }

    /// Modifie un accordage en conservant son identifiant. Le classique reste
    /// en lecture seule : il sert de repli aux morceaux supprimés.
    @discardableResult
    func update(id: String, name: String, pitches: [Int]) -> Bool {
        guard id != Tunings.standard.id else {
            errorMessage = "L'accordage classique n'est pas modifiable."
            return false
        }
        guard let index = tunings.firstIndex(where: { $0.id == id }),
              let name = Self.cleanedName(name), TuningPitches.isValid(pitches) else {
            errorMessage = "Accordage invalide : nom vide ou cordes incorrectes."
            return false
        }
        var updated = tunings
        updated[index] = Tuning(id: id, name: name, stringPitches: pitches)
        guard persist(updated) else { return false }
        tunings = updated
        return true
    }

    /// Supprime un accordage personnalisé. Les morceaux dont le manifeste porte
    /// ces cordes repassent en classique à l'affichage (voir `titles(using:in:)`) :
    /// leurs fichiers sont en lecture seule et gardent l'accordage de génération.
    func delete(id: String) {
        guard id != Tunings.standard.id else { return }
        let updated = tunings.filter { $0.id != id }
        guard updated.count != tunings.count, persist(updated) else { return }
        tunings = updated
    }

    /// Titres des morceaux générés avec cet accordage, d'après `manifest.tuning`.
    /// Un morceau sans accordage connu (champ absent ou accordage supprimé)
    /// est rattaché au classique.
    func titles(using tuning: Tuning, in scores: [ImportedScore]) -> [String] {
        let known = tunings.map(\.stringPitches)
        let isStandard = tuning.id == Tunings.standard.id
        return scores.filter { score in
            guard let pitches = score.manifest.tuning else { return isStandard }
            if pitches == tuning.stringPitches { return true }
            return isStandard && !known.contains(pitches)
        }
        .map(\.displayTitle)
    }

    private static func cleanedName(_ name: String) -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private func persist(_ updated: [Tuning]) -> Bool {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            let data = try encoder.encode(updated)
            try data.write(to: fileURL, options: .atomic)
            errorMessage = nil
            return true
        } catch {
            errorMessage = "Impossible d'enregistrer les accordages. \(error.localizedDescription)"
            return false
        }
    }

    private static func load(from url: URL) -> (tunings: [Tuning], error: String?) {
        guard FileManager.default.fileExists(atPath: url.path) else {
            return ([Tunings.standard], nil)
        }
        do {
            let data = try Data(contentsOf: url)
            let decoded = try JSONDecoder().decode([Tuning].self, from: data)
            return (normalized(decoded), nil)
        } catch {
            return (
                [Tunings.standard],
                "Accordages enregistrés illisibles, classique utilisé. \(error.localizedDescription)"
            )
        }
    }

    /// Remet le classique en tête et écarte les entrées inutilisables.
    private static func normalized(_ loaded: [Tuning]) -> [Tuning] {
        var seen: Set<String> = [Tunings.standard.id]
        let custom = loaded.filter { tuning in
            tuning.id != Tunings.standard.id
                && !tuning.id.isEmpty
                && TuningPitches.isValid(tuning.stringPitches)
                && seen.insert(tuning.id).inserted
        }
        return [Tunings.standard] + custom
    }
}

import Foundation

/// Sélection des chapitres de la feuille « Chapitres » : le morceau entier,
/// une liste de chapitres, ou rien. Le morceau entier est exclusif avec les
/// chapitres, et un chapitre coché désélectionne le morceau entier.
struct ChapterSelection: Equatable {
    /// Le morceau entier est retenu : aucune génération par chapitre.
    var includesWholeSong = true
    /// Chapitres retenus, indexés à partir de 1 comme le CLI.
    var chapterIndices: Set<Int> = []

    /// Rien n'est retenu : la validation est impossible.
    var isEmpty: Bool { !includesWholeSong && chapterIndices.isEmpty }

    /// Tous les chapitres connus sont cochés, sans le morceau entier.
    func selectsAll(_ all: [Int]) -> Bool {
        !includesWholeSong && !all.isEmpty && chapterIndices == Set(all)
    }

    /// Bascule la carte « Tout le morceau ». La désélectionner vide aussi les
    /// chapitres, pour ne pas retomber sur une sélection implicite.
    mutating func toggleWholeSong() {
        includesWholeSong.toggle()
        chapterIndices = []
    }

    /// Bascule un chapitre. Le premier chapitre coché sort du morceau entier.
    mutating func toggle(chapter index: Int) {
        includesWholeSong = false
        if chapterIndices.contains(index) {
            chapterIndices.remove(index)
        } else {
            chapterIndices.insert(index)
        }
    }

    mutating func selectAll(_ all: [Int]) {
        includesWholeSong = false
        chapterIndices = Set(all)
    }

    mutating func deselectAll() {
        includesWholeSong = false
        chapterIndices = []
    }

    /// Oublie les chapitres qui ne sont plus dans la liste rechargée.
    mutating func restrict(to available: [Int]) {
        guard !includesWholeSong else { return }
        chapterIndices.formIntersection(available)
    }

    /// Chapitres à transcrire, dans l'ordre du CLI. `nil` désigne la vidéo
    /// entière : la sélection vide y retombe, comme avant l'arrivée des
    /// vignettes, pour que le bouton « Générer » reste utile.
    var generationArgument: [Int?] {
        includesWholeSong || chapterIndices.isEmpty ? [nil] : chapterIndices.sorted().map { Optional($0) }
    }
}

import Foundation

struct ChapterSelection: Equatable {
    var includesWholeSong = true
    var chapterIndices: Set<Int> = []

    var isEmpty: Bool { !includesWholeSong && chapterIndices.isEmpty }

    func selectsAll(_ all: [Int]) -> Bool {
        !includesWholeSong && !all.isEmpty && chapterIndices == Set(all)
    }

    mutating func toggleWholeSong() {
        includesWholeSong.toggle()
        chapterIndices = []
    }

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

    mutating func restrict(to available: [Int]) {
        guard !includesWholeSong else { return }
        chapterIndices.formIntersection(available)
    }

    var generationArgument: [Int?] {
        includesWholeSong || chapterIndices.isEmpty ? [nil] : chapterIndices.sorted().map { Optional($0) }
    }
}

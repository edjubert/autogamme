import Foundation
import XCTest
@testable import AutoSheetApp

/// Logique de sélection de la feuille « Chapitres » : bascule, tout
/// sélectionner/désélectionner et exclusivité du morceau entier. La vue ne fait
/// que relayer ces règles, elles sont donc vérifiées ici.
final class ChapterSelectionTests: XCTestCase {
    func testStartsOnTheWholeSong() {
        let selection = ChapterSelection()
        XCTAssertTrue(selection.includesWholeSong)
        XCTAssertTrue(selection.chapterIndices.isEmpty)
        XCTAssertFalse(selection.isEmpty)
        XCTAssertEqual(selection.generationArgument, [nil])
    }

    func testTogglingAChapterLeavesTheWholeSong() {
        var selection = ChapterSelection()
        selection.toggle(chapter: 2)
        XCTAssertFalse(selection.includesWholeSong)
        XCTAssertEqual(selection.chapterIndices, [2])
        XCTAssertEqual(selection.generationArgument, [2])
    }

    func testTogglingAChapterTwiceClearsTheSelection() {
        var selection = ChapterSelection()
        selection.toggle(chapter: 1)
        selection.toggle(chapter: 1)
        XCTAssertTrue(selection.chapterIndices.isEmpty)
        XCTAssertTrue(selection.isEmpty)
        // La génération retombe sur la vidéo entière, comme avant la sélection.
        XCTAssertEqual(selection.generationArgument, [nil])
    }

    func testTogglingTheWholeSongClearsTheChapters() {
        var selection = ChapterSelection()
        selection.selectAll([1, 2, 3])
        selection.toggleWholeSong()
        XCTAssertTrue(selection.includesWholeSong)
        XCTAssertTrue(selection.chapterIndices.isEmpty)
        XCTAssertEqual(selection.generationArgument, [nil])

        selection.toggleWholeSong()
        XCTAssertFalse(selection.includesWholeSong)
        XCTAssertTrue(selection.isEmpty)
    }

    func testSelectAllAndDeselectAll() {
        let all = [1, 2, 3]
        var selection = ChapterSelection()
        XCTAssertFalse(selection.selectsAll(all))

        selection.selectAll(all)
        XCTAssertTrue(selection.selectsAll(all))
        XCTAssertFalse(selection.includesWholeSong)
        XCTAssertEqual(selection.generationArgument, [1, 2, 3])

        selection.deselectAll()
        XCTAssertFalse(selection.selectsAll(all))
        XCTAssertTrue(selection.isEmpty)
        XCTAssertEqual(selection.generationArgument, [nil])
    }

    func testSelectsAllNeedsEveryChapter() {
        var selection = ChapterSelection()
        selection.toggle(chapter: 1)
        XCTAssertFalse(selection.selectsAll([1, 2]))
        selection.toggle(chapter: 2)
        XCTAssertTrue(selection.selectsAll([1, 2]))
        XCTAssertFalse(selection.selectsAll([]))
    }

    func testChaptersAreGeneratedInOrder() {
        var selection = ChapterSelection()
        selection.toggle(chapter: 3)
        selection.toggle(chapter: 1)
        XCTAssertEqual(selection.generationArgument, [1, 3])
    }

    func testRestrictDropsChaptersThatDisappeared() {
        var selection = ChapterSelection()
        selection.selectAll([1, 2, 4])
        selection.restrict(to: [1, 2, 3])
        XCTAssertEqual(selection.chapterIndices, [1, 2])

        // Le morceau entier n'est pas concerné par la liste rechargée.
        var wholeSong = ChapterSelection()
        wholeSong.restrict(to: [2])
        XCTAssertTrue(wholeSong.includesWholeSong)
    }
}

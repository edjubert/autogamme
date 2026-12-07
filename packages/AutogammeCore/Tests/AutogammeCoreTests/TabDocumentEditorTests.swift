import XCTest
import AutogammeCore

final class TabDocumentEditorTests: XCTestCase {
    private let tuning = [40, 45, 50, 55, 59, 64]

    private func makeEditor(_ notes: [TabDocumentNote] = []) -> TabDocumentEditor {
        TabDocumentEditor(
            document: TabDocument(tuning: tuning, beatsPerBar: 4, cellMs: 100, beats: nil, notes: notes)
        )
    }

    // MARK: - Saisie

    func testSetFretCreatesANoteAndKeepsNotesSorted() {
        var editor = makeEditor()
        XCTAssertTrue(editor.setFret(cell: 8, string: 2, fret: 7))
        XCTAssertTrue(editor.setFret(cell: 3, string: 5, fret: 0))
        XCTAssertEqual(editor.document.notes, [
            TabDocumentNote(cell: 3, string: 5, fret: 0),
            TabDocumentNote(cell: 8, string: 2, fret: 7),
        ])
        XCTAssertEqual(editor.note(cell: 8, string: 2)?.fret, 7)
    }

    func testSetFretReplacesTheFretAndKeepsTheHarmonicFlag() {
        var editor = makeEditor([TabDocumentNote(cell: 4, string: 1, fret: 3, harmonic: true)])
        XCTAssertTrue(editor.setFret(cell: 4, string: 1, fret: 12))
        XCTAssertEqual(editor.document.notes, [TabDocumentNote(cell: 4, string: 1, fret: 12, harmonic: true)])
    }

    func testSetFretRejectsOutOfBoundsValuesWithoutTouchingTheDocument() {
        var editor = makeEditor([TabDocumentNote(cell: 2, string: 0, fret: 5)])
        let before = editor.document.notes
        XCTAssertFalse(editor.setFret(cell: 2, string: 0, fret: TabDocumentEditor.maxFret + 1))
        XCTAssertFalse(editor.setFret(cell: 2, string: 0, fret: -1))
        XCTAssertFalse(editor.setFret(cell: 2, string: tuning.count, fret: 3))
        XCTAssertFalse(editor.setFret(cell: 2, string: -1, fret: 3))
        XCTAssertFalse(editor.setFret(cell: -1, string: 0, fret: 3))
        XCTAssertFalse(editor.setFret(cell: TabDocumentEditor.maxCell + 1, string: 0, fret: 3))
        XCTAssertEqual(editor.document.notes, before)
        XCTAssertFalse(editor.canUndo)
    }

    func testDigitEntryOnTheSameCellCoalescesIntoOneUndoStep() {
        var editor = makeEditor()
        XCTAssertTrue(editor.setFret(cell: 1, string: 3, fret: 1, coalesce: true))
        XCTAssertTrue(editor.setFret(cell: 1, string: 3, fret: 12, coalesce: true))
        XCTAssertEqual(editor.note(cell: 1, string: 3)?.fret, 12)
        XCTAssertTrue(editor.undo())
        XCTAssertNil(editor.note(cell: 1, string: 3))
        XCTAssertFalse(editor.canUndo)
    }

    // MARK: - Suppression

    func testRemoveNoteRemovesOnlyTheRequestedPosition() {
        var editor = makeEditor([
            TabDocumentNote(cell: 0, string: 0, fret: 1),
            TabDocumentNote(cell: 0, string: 1, fret: 2),
            TabDocumentNote(cell: 1, string: 0, fret: 3),
        ])
        XCTAssertTrue(editor.removeNote(cell: 0, string: 1))
        XCTAssertEqual(editor.document.notes, [
            TabDocumentNote(cell: 0, string: 0, fret: 1),
            TabDocumentNote(cell: 1, string: 0, fret: 3),
        ])
        XCTAssertFalse(editor.removeNote(cell: 0, string: 1))
    }

    // MARK: - Déplacement

    func testMoveNoteKeepsTheFretAndMovesTheCell() {
        var editor = makeEditor([TabDocumentNote(cell: 2, string: 3, fret: 9)])
        XCTAssertTrue(editor.moveNote(fromCell: 2, fromString: 3, toCell: 5, toString: 1))
        XCTAssertEqual(editor.document.notes, [TabDocumentNote(cell: 5, string: 1, fret: 9)])
    }

    func testMoveNoteOntoAnOccupiedCellReplacesTheExistingNote() {
        var editor = makeEditor([
            TabDocumentNote(cell: 0, string: 0, fret: 3, harmonic: true),
            TabDocumentNote(cell: 4, string: 2, fret: 7),
        ])
        XCTAssertTrue(editor.moveNote(fromCell: 0, fromString: 0, toCell: 4, toString: 2))
        XCTAssertEqual(editor.document.notes, [TabDocumentNote(cell: 4, string: 2, fret: 3, harmonic: true)])
    }

    func testMoveNoteToItsOwnPositionIsIgnored() {
        var editor = makeEditor([TabDocumentNote(cell: 6, string: 4, fret: 2)])
        XCTAssertFalse(editor.moveNote(fromCell: 6, fromString: 4, toCell: 6, toString: 4))
        XCTAssertFalse(editor.canUndo)
    }

    func testMoveNoteOutOfBoundsLeavesTheDocumentUntouched() {
        var editor = makeEditor([TabDocumentNote(cell: 6, string: 4, fret: 2)])
        XCTAssertFalse(editor.moveNote(fromCell: 6, fromString: 4, toCell: 6, toString: tuning.count))
        XCTAssertFalse(editor.moveNote(fromCell: 6, fromString: 4, toCell: -3, toString: 0))
        XCTAssertFalse(editor.moveNote(fromCell: 9, fromString: 4, toCell: 6, toString: 4))
        XCTAssertEqual(editor.document.notes, [TabDocumentNote(cell: 6, string: 4, fret: 2)])
        XCTAssertFalse(editor.canUndo)
    }

    // MARK: - Harmoniques

    func testToggleHarmonicFlipsTheFlagBothWays() {
        var editor = makeEditor([TabDocumentNote(cell: 0, string: 0, fret: 5)])
        XCTAssertTrue(editor.toggleHarmonic(cell: 0, string: 0))
        XCTAssertEqual(editor.note(cell: 0, string: 0)?.harmonic, true)
        XCTAssertTrue(editor.toggleHarmonic(cell: 0, string: 0))
        XCTAssertEqual(editor.note(cell: 0, string: 0)?.harmonic, false)
        XCTAssertFalse(editor.toggleHarmonic(cell: 1, string: 0))
    }

    // MARK: - Annuler / rétablir

    func testUndoAndRedoWalkThroughTheHistory() {
        var editor = makeEditor()
        XCTAssertTrue(editor.setFret(cell: 0, string: 0, fret: 4))
        XCTAssertTrue(editor.setFret(cell: 0, string: 1, fret: 5))
        XCTAssertTrue(editor.canUndo)
        XCTAssertFalse(editor.canRedo)

        XCTAssertTrue(editor.undo())
        XCTAssertEqual(editor.document.notes, [TabDocumentNote(cell: 0, string: 0, fret: 4)])
        XCTAssertTrue(editor.canRedo)

        XCTAssertTrue(editor.undo())
        XCTAssertTrue(editor.document.notes.isEmpty)
        XCTAssertFalse(editor.canUndo)

        XCTAssertTrue(editor.redo())
        XCTAssertTrue(editor.redo())
        XCTAssertEqual(editor.document.notes.count, 2)
        XCTAssertFalse(editor.canRedo)
    }

    func testUndoAfterMoveRestoresTheReplacedNote() {
        var editor = makeEditor([
            TabDocumentNote(cell: 0, string: 0, fret: 3),
            TabDocumentNote(cell: 4, string: 2, fret: 7),
        ])
        XCTAssertTrue(editor.moveNote(fromCell: 0, fromString: 0, toCell: 4, toString: 2))
        XCTAssertTrue(editor.undo())
        XCTAssertEqual(editor.document.notes, [
            TabDocumentNote(cell: 0, string: 0, fret: 3),
            TabDocumentNote(cell: 4, string: 2, fret: 7),
        ])
    }

    func testANewEditClearsTheRedoStack() {
        var editor = makeEditor()
        XCTAssertTrue(editor.setFret(cell: 0, string: 0, fret: 4))
        XCTAssertTrue(editor.undo())
        XCTAssertTrue(editor.canRedo)
        XCTAssertTrue(editor.setFret(cell: 1, string: 0, fret: 6))
        XCTAssertFalse(editor.canRedo)
    }

    func testUndoHistoryIsBounded() {
        var editor = makeEditor()
        for cell in 0...TabDocumentEditor.undoDepth + 20 {
            XCTAssertTrue(editor.setFret(cell: cell, string: 0, fret: 1))
        }
        var undone = 0
        while editor.undo() {
            undone += 1
        }
        XCTAssertEqual(undone, TabDocumentEditor.undoDepth)
    }

    // MARK: - Indicateur de modifications

    func testUnsavedChangesFollowTheSavedBaseline() {
        var editor = makeEditor()
        XCTAssertFalse(editor.hasUnsavedChanges)
        XCTAssertTrue(editor.setFret(cell: 0, string: 0, fret: 4))
        XCTAssertTrue(editor.hasUnsavedChanges)
        editor.markSaved()
        XCTAssertFalse(editor.hasUnsavedChanges)
        XCTAssertTrue(editor.undo())
        XCTAssertTrue(editor.hasUnsavedChanges)
    }

    func testNotesLoadedOutOfOrderAreSorted() {
        let editor = makeEditor([
            TabDocumentNote(cell: 5, string: 1, fret: 3),
            TabDocumentNote(cell: 5, string: 0, fret: 2),
            TabDocumentNote(cell: 2, string: 4, fret: 1),
        ])
        XCTAssertEqual(editor.document.notes, [
            TabDocumentNote(cell: 2, string: 4, fret: 1),
            TabDocumentNote(cell: 5, string: 0, fret: 2),
            TabDocumentNote(cell: 5, string: 1, fret: 3),
        ])
    }

    // MARK: - Géométrie du système

    private func makeLayout(firstCell: Int = 32, scale: CGFloat = 1) -> TabSystemLayout {
        TabSystemLayout(firstCell: firstCell, cellCount: 32, cellsPerBar: 16, stringCount: 6, scale: scale)
    }

    func testEveryCellCentreMapsBackToItsCell() {
        let layout = makeLayout()
        for cell in layout.firstCell..<(layout.firstCell + layout.cellCount) {
            XCTAssertEqual(layout.cell(atX: layout.cellCenter(cell)), cell)
            XCTAssertEqual(layout.cell(atX: layout.cellStart(cell) + 1), cell)
        }
    }

    func testCellHitTestingIsClampedToTheSystem() {
        let layout = makeLayout()
        XCTAssertEqual(layout.cell(atX: 0), layout.firstCell)
        XCTAssertEqual(layout.cell(atX: layout.labelWidth - 10), layout.firstCell)
        XCTAssertEqual(layout.cell(atX: layout.width + 500), layout.firstCell + layout.cellCount - 1)
    }

    func testTheHighestStringIsDrawnOnTheTopRow() {
        let layout = makeLayout()
        XCTAssertEqual(layout.rowY(0), layout.topInset)
        XCTAssertEqual(layout.y(forString: 5), layout.topInset)
        XCTAssertEqual(layout.y(forString: 0), layout.topInset + 5 * layout.rowHeight)
        for string in 0..<6 {
            XCTAssertEqual(layout.string(atY: layout.y(forString: string)), string)
        }
        XCTAssertEqual(layout.string(atY: -40), 5)
        XCTAssertEqual(layout.string(atY: layout.height + 40), 0)
    }

    func testNoteRectIsCentredOnTheGridCrossing() {
        let layout = makeLayout()
        let rect = layout.noteRect(cell: 40, string: 2)
        XCTAssertEqual(rect.midX, layout.cellCenter(40), accuracy: 0.001)
        XCTAssertEqual(rect.midY, layout.y(forString: 2), accuracy: 0.001)
        XCTAssertEqual(rect.width, layout.cellWidth, accuracy: 0.001)
        XCTAssertEqual(rect.height, layout.rowHeight, accuracy: 0.001)
    }

    func testZoomScalesTheWholeGrid() {
        let normal = makeLayout()
        let zoomed = makeLayout(scale: 2)
        XCTAssertEqual(zoomed.cellWidth, normal.cellWidth * 2, accuracy: 0.001)
        XCTAssertEqual(zoomed.height, TabSystemLayout.baseTopInset * 2 + 5 * TabSystemLayout.baseRowHeight * 2 + TabSystemLayout.baseBottomInset * 2, accuracy: 0.001)
    }
}

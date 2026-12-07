import AutoSheetCore
import CoreGraphics
import XCTest
@testable import AutoSheetApp

/// Géométrie du manche, conversion (corde, frette) -> point et fenêtre de notes
/// affichée autour de la case courante. La vue ne fait que dessiner ces valeurs,
/// elles sont donc vérifiées ici.
final class NeckLayoutTests: XCTestCase {
    private func layout(fretCount: Int = 19, available: CGSize = .zero) -> NeckLayout {
        NeckLayout(stringCount: 6, fretCount: fretCount, available: available)
    }

    private func note(_ cell: Int, _ string: Int, _ fret: Int) -> TabDocumentNote {
        TabDocumentNote(cell: cell, string: string, fret: fret)
    }

    // MARK: - Largeurs

    func testFretWidthFallsBackToTheMinimumWithoutAvailableWidth() {
        XCTAssertEqual(layout().fretWidth, NeckLayout.minimumFretWidth)
    }

    func testFretWidthExpandsToFillAWideWindow() {
        // (900 - 54) / 19 = 44,5 : la case garde une largeur entière.
        XCTAssertEqual(layout(available: CGSize(width: 900, height: 300)).fretWidth, 44)
    }

    func testFretWidthIsCappedOnVeryWideWindows() {
        XCTAssertEqual(layout(available: CGSize(width: 2000, height: 300)).fretWidth, NeckLayout.maximumFretWidth)
    }

    func testFretWidthStaysUsableOnANarrowWindow() {
        // Vingt-quatre frettes dans 500 pt ne tiennent pas : le manche défile.
        let narrow = layout(fretCount: 24, available: CGSize(width: 500, height: 300))
        XCTAssertEqual(narrow.fretWidth, NeckLayout.minimumFretWidth)
        XCTAssertGreaterThan(narrow.width, 500)
    }

    func testRowGapGrowsWithTheHeight() {
        XCTAssertEqual(layout().rowGap, NeckLayout.minimumRowGap)
        XCTAssertEqual(layout(available: CGSize(width: 900, height: 300)).rowGap, NeckLayout.maximumRowGap)
        XCTAssertEqual(layout(available: CGSize(width: 900, height: 160)).rowGap, 25)
    }

    // MARK: - Frettes et cordes

    func testFretLinesStartAtTheNutAndKeepTheCellWidth() {
        let layout = layout()
        XCTAssertEqual(layout.fretLineX(0), NeckLayout.labelWidth)
        XCTAssertEqual(layout.fretLineX(1) - layout.fretLineX(0), layout.fretWidth)
        XCTAssertEqual(layout.fretLineX(19), layout.width)
    }

    func testFretCellCentersSitBetweenTheirLines() {
        let layout = layout()
        XCTAssertEqual(layout.fretCellCenter(3), layout.fretLineX(2) + layout.fretWidth / 2)
        XCTAssertEqual(layout.fretCellCenter(3), NeckLayout.labelWidth + 2.5 * layout.fretWidth)
    }

    func testOpenStringsSitJustBeforeTheNut() {
        let layout = layout()
        XCTAssertEqual(layout.fretCellCenter(0), layout.nutX - layout.openNoteOffset)
        XCTAssertLessThan(layout.fretCellCenter(0), layout.nutX)
        // La pastille ne mord pas sur le libellé d'accordage.
        XCTAssertGreaterThan(layout.fretCellCenter(0) - layout.noteDiameter / 2, layout.labelX)
    }

    func testLowestStringIsDrawnAtTheBottom() {
        let layout = layout()
        XCTAssertGreaterThan(layout.stringY(0), layout.stringY(5))
        XCTAssertEqual(layout.stringY(0) - layout.stringY(1), layout.rowGap)
        XCTAssertEqual(layout.stringY(0), layout.height - NeckLayout.bottomInset)
    }

    func testStringThicknessDecreasesTowardsTheTreble() {
        let layout = layout()
        let widths = (0..<6).map { layout.lineWidth(forString: $0) }
        XCTAssertEqual(widths, widths.sorted(by: >), "les cordes graves restent les plus épaisses")
        XCTAssertGreaterThan(widths[0], widths[5])
    }

    // MARK: - Conversion d'une note

    func testNotePointCombinesItsFretAndItsString() {
        let layout = layout()
        XCTAssertEqual(
            layout.notePoint(fret: 5, string: 1),
            CGPoint(x: NeckLayout.labelWidth + 4.5 * layout.fretWidth, y: layout.stringY(1))
        )
    }

    func testOpenNoteIsDrawnInTheGutterLeftOfTheNut() {
        let layout = layout()
        let point = layout.notePoint(fret: 0, string: 5)
        XCTAssertEqual(point.x, layout.nutX - layout.openNoteOffset)
        XCTAssertLessThan(point.x, layout.nutX)
    }

    func testOutOfRangeFretsAndStringsAreClamped() {
        let layout = layout()
        XCTAssertEqual(layout.notePoint(fret: 25, string: 9), layout.notePoint(fret: 19, string: 5))
    }

    // MARK: - Nombre de frettes et repères

    func testFretCountDefaultsToNineteen() {
        XCTAssertEqual(NeckLayout.fretCount(forMaximumFret: 0), 19)
        XCTAssertEqual(NeckLayout.fretCount(forMaximumFret: 12), 19)
        XCTAssertEqual(NeckLayout.fretCount(forMaximumFret: 19), 19)
    }

    func testFretCountGrowsToTwentyFourForHighNotes() {
        XCTAssertEqual(NeckLayout.fretCount(forMaximumFret: 20), 24)
        XCTAssertEqual(NeckLayout.fretCount(forMaximumFret: 24), 24)
    }

    func testMarkersOnlyOnUsualFrets() {
        let layout = layout()
        for fret in [3, 5, 7, 9, 12, 15, 17, 19] {
            XCTAssertTrue(layout.hasMarker(at: fret), "repère attendu frette \(fret)")
            XCTAssertFalse(layout.markerY(at: fret).isEmpty)
        }
        for fret in [0, 1, 2, 4, 6, 11, 13, 20, 24] {
            XCTAssertFalse(layout.hasMarker(at: fret), "aucun repère frette \(fret)")
            XCTAssertTrue(layout.markerY(at: fret).isEmpty)
        }
    }

    func testMarkerBeyondTheDrawnNeckIsIgnored() {
        XCTAssertFalse(layout().hasMarker(at: 24))
        XCTAssertTrue(layout(fretCount: 24).hasMarker(at: 24))
    }

    func testTwelfthFretHasTwoDotsOnSixStrings() {
        let layout = layout()
        XCTAssertTrue(layout.isDoubleMarker(at: 12))
        XCTAssertFalse(layout.isDoubleMarker(at: 5))
        XCTAssertEqual(layout.markerY(at: 12).count, 2, "la frette 12 porte deux points")
        XCTAssertEqual(layout.markerY(at: 5).count, 1)
    }

    func testSingleMarkerSitsBetweenTheMiddleStrings() {
        let layout = layout()
        XCTAssertEqual(layout.markerY(at: 5), [layout.gapY(between: 2, and: 3)])
        // Entre les cordes 2 et 3 d'un manche à six cordes : le milieu du manche.
        XCTAssertEqual(layout.markerY(at: 5)[0], NeckLayout.topInset + 2.5 * layout.rowGap)
    }

    func testDoubleMarkerDotsAreSymmetric() {
        let layout = layout()
        let ys = layout.markerY(at: 12)
        XCTAssertEqual(ys[0], layout.gapY(between: 1, and: 2))
        XCTAssertEqual(ys[1], layout.gapY(between: 3, and: 4))
        XCTAssertEqual(ys[0] + ys[1], layout.stringY(0) + layout.stringY(5))
    }

    // MARK: - Fenêtre courante

    func testWholeSongKeepsEveryNote() {
        let notes = [note(0, 0, 3), note(10, 1, 5), note(30, 2, 7)]
        XCTAssertEqual(NeckWindow.notes(notes, mode: .wholeSong, cursorCell: 10), notes)
    }

    func testCurrentPositionKeepsOnlyTheWindowAroundTheCursor() {
        let notes = [note(0, 0, 3), note(10, 1, 5), note(30, 2, 7)]
        let visible = NeckWindow.notes(notes, mode: .currentPosition, cursorCell: 12)
        // Fenêtre 0...24 : la case 30 sort, la case 10 reste.
        XCTAssertEqual(visible, [note(0, 0, 3), note(10, 1, 5)])
    }

    func testCurrentPositionWindowIsBoundedByTheRadius() {
        let notes = [note(0, 0, 3), note(12, 1, 5), note(13, 2, 7)]
        let visible = NeckWindow.notes(notes, mode: .currentPosition, cursorCell: 0)
        XCTAssertEqual(visible, [note(0, 0, 3), note(12, 1, 5)])
        XCTAssertEqual(NeckWindow.cellRange(around: 0), 0...NeckWindow.radius)
    }

    func testCurrentPositionWithoutCursorShowsTheWholeSong() {
        let notes = [note(0, 0, 3), note(40, 1, 5)]
        XCTAssertEqual(NeckWindow.notes(notes, mode: .currentPosition, cursorCell: nil), notes)
    }

    func testFocusFretTargetsTheNotesOfTheCurrentCell() {
        let notes = [note(4, 0, 3), note(4, 1, 5), note(9, 2, 12)]
        XCTAssertEqual(NeckWindow.focusFret(notes, cursorCell: 4), 4)
    }

    func testFocusFretIsNilWhenTheCellIsSilent() {
        let notes = [note(4, 0, 3)]
        XCTAssertNil(NeckWindow.focusFret(notes, cursorCell: 5))
        XCTAssertNil(NeckWindow.focusFret(notes, cursorCell: nil))
    }

    // MARK: - Pastilles

    func testDotsCollapseTheSamePositionPlayedManyTimes() {
        let notes = [note(0, 0, 3), note(40, 0, 3), note(80, 0, 3)]
        let dots = NeckWindow.dots(notes, cursorCell: nil)
        XCTAssertEqual(dots.past, [NeckPosition(string: 0, fret: 3)])
        XCTAssertTrue(dots.active.isEmpty)
    }

    func testDotsPreferTheCurrentCell() {
        let notes = [note(90, 2, 5), note(4, 2, 5)]
        let dots = NeckWindow.dots(notes, cursorCell: 4)
        XCTAssertEqual(dots.active, [NeckPosition(string: 2, fret: 5)])
        XCTAssertTrue(dots.past.isEmpty, "la position de la case courante n'est pas dessinée deux fois")
    }

    func testDotsAreSortedByStringThenFret() {
        let notes = [note(1, 4, 2), note(1, 0, 7), note(1, 0, 3)]
        let dots = NeckWindow.dots(notes, cursorCell: nil)
        XCTAssertEqual(dots.past, [
            NeckPosition(string: 0, fret: 3),
            NeckPosition(string: 0, fret: 7),
            NeckPosition(string: 4, fret: 2),
        ])
    }

    func testDotsAreEmptyWithoutNotes() {
        let dots = NeckWindow.dots([], cursorCell: 3)
        XCTAssertEqual(dots, NeckDots(past: [], active: []))
    }

    // MARK: - Défilement

    func testNeckThatFitsDoesNotScroll() {
        let layout = layout()
        XCTAssertLessThan(layout.width, 900)
        XCTAssertEqual(layout.offset(centeringFret: 12, viewportWidth: 900), 0)
    }

    func testScrollCentersTheActiveFret() {
        let layout = layout()
        XCTAssertEqual(
            layout.offset(centeringFret: 10, viewportWidth: 300),
            layout.fretCellCenter(10) - 150
        )
    }

    func testScrollStopsAtBothEndsOfTheNeck() {
        let layout = layout()
        let viewport: CGFloat = 300
        XCTAssertEqual(layout.offset(centeringFret: 1, viewportWidth: viewport), 0)
        XCTAssertEqual(
            layout.offset(centeringFret: 19, viewportWidth: viewport),
            layout.width - viewport
        )
    }

    func testScrollIsZeroWithoutViewport() {
        XCTAssertEqual(layout().offset(centeringFret: 10, viewportWidth: 0), 0)
    }
}

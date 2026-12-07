import AutoSheetCore
import CoreGraphics
import XCTest
@testable import AutoSheetAppiOS

/// Mise en page de la tablature native : découpage selon la largeur.
final class TabLayoutTests: XCTestCase {
    // MARK: - Cases par système

    func testPortraitWidthFitsOneWholeMeasure() {
        // iPhone en portrait : environ 361 pt utiles, soit 16 cases à 4/4.
        XCTAssertEqual(TabLayout.cellsPerSystem(forWidth: 361, beatsPerBar: 4), 16)
    }

    func testLandscapeWidthFitsTwoMeasures() {
        XCTAssertEqual(TabLayout.cellsPerSystem(forWidth: 820, beatsPerBar: 4), 32)
    }

    func testWideWidthFitsThreeMeasures() {
        XCTAssertEqual(TabLayout.cellsPerSystem(forWidth: 992, beatsPerBar: 4), 48)
    }

    func testRoundingNeverExceedsTheAvailableWidth() {
        // Entre 8 et 15 cases utilisables on garde le minimum de 8, sinon on
        // tombe sur un nombre entier de mesures.
        for width in stride(from: 300.0, through: 700.0, by: 7.0) {
            let cells = TabLayout.cellsPerSystem(forWidth: CGFloat(width), beatsPerBar: 4)
            XCTAssertTrue(
                cells == TabLayout.minCellsPerSystem || cells % 16 == 0,
                "largeur \(width) : \(cells) cases"
            )
            let layout = TabLayout.systemLayout(
                firstCell: 0,
                cellsPerSystem: cells,
                beatsPerBar: 4,
                stringCount: 6,
                width: CGFloat(width)
            )
            XCTAssertEqual(layout.width, CGFloat(width), accuracy: 0.001)
            XCTAssertGreaterThanOrEqual(layout.cellWidth, TabLayout.minimumCellWidth)
        }
    }

    func testNarrowWidthKeepsEightCells() {
        XCTAssertEqual(TabLayout.cellsPerSystem(forWidth: 200, beatsPerBar: 4), 8)
        XCTAssertEqual(TabLayout.cellsPerSystem(forWidth: 0, beatsPerBar: 4), 8)
    }

    func testThreeFourRoundsToTwelveCells() {
        XCTAssertEqual(TabLayout.cellsPerSystem(forWidth: 361, beatsPerBar: 3), 12)
        XCTAssertEqual(TabLayout.cellsPerBar(beatsPerBar: 3), 12)
    }

    func testMissingBeatsPerBarDefaultsToFourFour() {
        XCTAssertEqual(TabLayout.cellsPerBar(beatsPerBar: nil), 16)
        XCTAssertEqual(
            TabLayout.cellsPerSystem(forWidth: 361, beatsPerBar: nil),
            TabLayout.cellsPerSystem(forWidth: 361, beatsPerBar: 4)
        )
    }

    // MARK: - Systèmes

    func testEmptyDocumentShowsOneSystem() {
        XCTAssertEqual(TabLayout.systems(lastCell: 0, cellsPerSystem: 16), [0])
    }

    func testSystemsCoverTheLastNote() {
        XCTAssertEqual(TabLayout.systems(lastCell: 15, cellsPerSystem: 16), [0])
        XCTAssertEqual(TabLayout.systems(lastCell: 16, cellsPerSystem: 16), [0, 16])
        XCTAssertEqual(TabLayout.systems(lastCell: 47, cellsPerSystem: 16), [0, 16, 32])
        XCTAssertEqual(TabLayout.systems(lastCell: 48, cellsPerSystem: 16), [0, 16, 32, 48])
    }

    func testSystemsStopAtTheEditorBound() {
        let systems = TabLayout.systems(lastCell: 1_000_000, cellsPerSystem: 16)
        XCTAssertEqual(systems.count, TabDocumentEditor.maxCell / 16 + 1)
        XCTAssertEqual(systems.last, 4096)
    }

    // MARK: - Géométrie

    func testSystemLayoutFillsWidthAndKeepsRowsAligned() {
        let layout = TabLayout.systemLayout(
            firstCell: 16,
            cellsPerSystem: 16,
            beatsPerBar: 4,
            stringCount: 6,
            width: 361
        )
        XCTAssertEqual(layout.firstCell, 16)
        XCTAssertEqual(layout.cellCount, 16)
        XCTAssertEqual(layout.cellsPerBar, 16)
        XCTAssertEqual(layout.stringCount, 6)
        XCTAssertEqual(layout.width, 361, accuracy: 0.001)
        XCTAssertEqual(layout.cellStart(16), layout.labelWidth, accuracy: 0.001)
        XCTAssertEqual(layout.cellCenter(31), layout.width - layout.cellWidth / 2, accuracy: 0.001)
        // Rangée 0 = corde la plus aiguë, la plus grave en bas.
        XCTAssertEqual(layout.row(forString: 5), 0)
        XCTAssertEqual(layout.row(forString: 0), 5)
        XCTAssertEqual(layout.cell(atX: layout.cellCenter(20)), 20)
    }
}

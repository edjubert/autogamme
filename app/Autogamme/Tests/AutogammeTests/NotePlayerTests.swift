import XCTest
@testable import Autogamme

@MainActor
final class NotePlayerTests: XCTestCase {
    func testEqualTemperedFrequencies() {
        XCTAssertEqual(NotePlayer.frequency(forMidi: 69), 440, accuracy: 0.001)
        XCTAssertEqual(NotePlayer.frequency(forMidi: 57), 220, accuracy: 0.001)
        XCTAssertEqual(NotePlayer.frequency(forMidi: 40), 82.4069, accuracy: 0.01)
    }

    func testOctaveDoublesFrequency() {
        for midi in [40, 45, 50, 64] {
            XCTAssertEqual(
                NotePlayer.frequency(forMidi: midi + 12),
                NotePlayer.frequency(forMidi: midi) * 2,
                accuracy: 0.001
            )
        }
    }
}

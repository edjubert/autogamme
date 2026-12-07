import XCTest
import AutogammeCore

final class PitchTrackerTests: XCTestCase {
    private let sampleRate = 22_050.0
    private let frame = 2_048

    // MARK: - Signaux de test

    private func sine(_ frequency: Double, amplitude: Float = 0.25) -> [Float] {
        (0..<frame).map { index in
            amplitude * Float(sin(2 * .pi * frequency * Double(index) / sampleRate))
        }
    }

    /// Bruit uniforme reproductible dans [-1, 1], sans dépendre du générateur système.
    private struct Noise {
        private var state: UInt64

        init(seed: UInt64) { self.state = seed }

        mutating func next() -> Float {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            let high = Float((state >> 40) & 0xFFFFFF) / Float(0x7FFF_FF)
            return high - 1
        }
    }

    private func noise(amplitude: Float, seed: UInt64 = 12_345) -> [Float] {
        var noise = Noise(seed: seed)
        return (0..<frame).map { _ in amplitude * noise.next() }
    }

    private func silence() -> [Float] {
        [Float](repeating: 0, count: frame)
    }

    private func midi(_ pitch: Int) -> Double {
        440 * pow(2.0, Double(pitch - 69) / 12)
    }

    private func cents(from frequency: Double, to reference: Double) -> Double {
        1_200 * log2(frequency / reference)
    }

    // MARK: - Hauteur juste et écart en cents

    func testSine110IsA2InTune() {
        var tracker = PitchTracker()
        let state = tracker.process(sine(110), sampleRate: sampleRate)

        XCTAssertEqual(state.note, 45)
        XCTAssertEqual(state.noteName, "A2")
        XCTAssertEqual(state.cents, 0, accuracy: 2)
        XCTAssertEqual(state.frequency, 110, accuracy: 0.2)
        XCTAssertTrue(state.inTune)
        XCTAssertFalse(state.listening)
        XCTAssertNil(state.string)
        XCTAssertGreaterThan(state.clarity, 0.9)
    }

    func testSine113ReportsAboutPlus47Cents() {
        var tracker = PitchTracker()
        let state = tracker.process(sine(113), sampleRate: sampleRate)

        XCTAssertEqual(state.note, 45)
        XCTAssertEqual(state.cents, 47, accuracy: 4)
        XCTAssertFalse(state.inTune)
    }

    // MARK: - Silence, bruit et clarté

    func testSilenceHasNoNote() {
        var tracker = PitchTracker()
        let state = tracker.process(silence(), sampleRate: sampleRate)

        XCTAssertNil(state.note)
        XCTAssertTrue(state.listening)
        XCTAssertEqual(state.clarity, 0, accuracy: 0.001)
        XCTAssertEqual(state.level, -.infinity)
    }

    func testWhiteNoiseHasNoNote() {
        var tracker = PitchTracker()
        for seed in 1...4 {
            let state = tracker.process(noise(amplitude: 0.3, seed: UInt64(seed)), sampleRate: sampleRate)
            XCTAssertNil(state.note)
            XCTAssertTrue(state.listening)
        }
    }

    func testLoudButUnclearSignalIsIgnored() {
        // Un sinus noyé dans du bruit : niveau franc, périodicité insuffisante.
        let tone = sine(110, amplitude: 0.1)
        let hiss = noise(amplitude: 0.4)
        let mixed = zip(tone, hiss).map { $0 + $1 }

        var tracker = PitchTracker()
        for _ in 0..<5 {
            let state = tracker.process(mixed, sampleRate: sampleRate)
            XCTAssertGreaterThan(state.level, tracker.config.levelFloor)
            XCTAssertNil(state.note)
            XCTAssertTrue(state.listening)
        }
    }

    // MARK: - Stabilité

    func testVibratoKeepsTheNote() {
        var tracker = PitchTracker()
        let shallow = 110 * pow(2.0, 20.0 / 1_200)
        let deep = 110 * pow(2.0, -20.0 / 1_200)

        for index in 0..<16 {
            let state = tracker.process(sine(index.isMultiple(of: 2) ? shallow : deep), sampleRate: sampleRate)
            XCTAssertEqual(state.note, 45, "trame \(index)")
            XCTAssertEqual(state.cents, 0, accuracy: 30, "trame \(index)")
        }
    }

    func testIsolatedOutlierIsRejected() {
        var tracker = PitchTracker()
        for _ in 0..<4 { _ = tracker.process(sine(110), sampleRate: sampleRate) }

        let spike = tracker.process(sine(220), sampleRate: sampleRate)
        XCTAssertEqual(spike.note, 45, "une trame aberrante ne doit pas changer la note")

        let back = tracker.process(sine(110), sampleRate: sampleRate)
        XCTAssertEqual(back.note, 45)
        XCTAssertEqual(back.cents, 0, accuracy: 2)
    }

    func testNoteChangeWaitsForConfirmation() {
        var tracker = PitchTracker()
        for _ in 0..<4 { _ = tracker.process(sine(110), sampleRate: sampleRate) }

        XCTAssertEqual(tracker.process(sine(220), sampleRate: sampleRate).note, 45)
        XCTAssertEqual(tracker.process(sine(220), sampleRate: sampleRate).note, 45)
        XCTAssertEqual(tracker.process(sine(220), sampleRate: sampleRate).note, 57)
        XCTAssertEqual(tracker.state.note, 57)
    }

    func testNoteIsHeldHalfASecondThenReleased() {
        // Cadence de l'app : trames de 4096 à 48 kHz, soit 85 ms.
        let rate = 48_000.0
        let long = (0..<4_096).map { index in
            0.25 * Float(sin(2 * .pi * 110 * Double(index) / rate))
        }
        var tracker = PitchTracker()
        for _ in 0..<4 {
            XCTAssertEqual(tracker.process(long, sampleRate: rate).note, 45)
        }

        let quiet = [Float](repeating: 0, count: 4_096)
        for index in 0..<5 {
            let state = tracker.process(quiet, sampleRate: rate)
            XCTAssertEqual(state.note, 45, "maintien, trame \(index)")
        }
        XCTAssertTrue(tracker.process(quiet, sampleRate: rate).listening)
    }

    // MARK: - Accordage

    func testKoyunbabaSnapsToTheTargetString() {
        let koyunbaba = Tuning(
            id: "koyunbaba",
            name: "Koyunbaba",
            stringPitches: [38, 45, 50, 57, 62, 65]
        )

        var tracker = PitchTracker(tuning: koyunbaba)
        let state = tracker.process(sine(midi(65)), sampleRate: sampleRate)
        XCTAssertEqual(state.string, 5)
        XCTAssertEqual(state.note, 65)
        XCTAssertEqual(state.noteName, "F4")
        XCTAssertEqual(state.cents, 0, accuracy: 2)
        XCTAssertTrue(state.inTune)

        // Huit cents au-dessus : la corde tient, le lissage rejoint la mesure
        // en quelques trames et sort de la zone verte.
        let sharp = midi(65) * pow(2.0, 8.0 / 1_200)
        for _ in 0..<5 {
            let detuned = tracker.process(sine(sharp), sampleRate: sampleRate)
            XCTAssertEqual(detuned.string, 5, "un écart de 8 cents reste sur la même corde")
            XCTAssertEqual(detuned.note, 65)
        }
        XCTAssertEqual(tracker.state.cents, 8, accuracy: 3)
        XCTAssertFalse(tracker.state.inTune)

        // Do3 n'est pas une corde de Koyunbaba : retour au mode chromatique,
        // la corde la plus proche (Ré3) est à deux tons.
        var chromatic = PitchTracker(tuning: koyunbaba)
        let offString = chromatic.process(sine(midi(48)), sampleRate: sampleRate)
        XCTAssertNil(offString.string)
        XCTAssertEqual(offString.note, 48)
        XCTAssertEqual(offString.noteName, "C3")
        XCTAssertLessThan(abs(offString.cents), 3)
    }

    // MARK: - Réglages

    func testReleaseAndResetClearTheTrackedNote() {
        var tracker = PitchTracker()
        XCTAssertEqual(tracker.process(sine(110), sampleRate: sampleRate).note, 45)
        tracker.setTuning(Tunings.standard)
        XCTAssertTrue(tracker.state.listening)
        XCTAssertNil(tracker.state.note)
    }
}

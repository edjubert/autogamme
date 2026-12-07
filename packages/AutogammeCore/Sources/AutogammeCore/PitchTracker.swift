import Foundation

/// Thresholds and timing of the tuner state machine. The defaults target a
/// nylon-string guitar through a built-in microphone.
public struct PitchTrackerConfig: Equatable {
    public var frequencyRange: ClosedRange<Double> = 70...400
    public var levelFloor: Double = -45
    public var minClarity: Double = 0.85
    public var medianLength: Int = 5
    public var outlierCents: Double = 50
    public var smoothing: Double = 0.3
    public var confirmFrames: Int = 3
    public var confirmDuration: TimeInterval = 0.25
    public var holdDuration: TimeInterval = 0.5
    public var stringWindowCents: Double = 50
    public var stringReleaseCents: Double = 65
    public var inTuneCents: Double = 5

    public init() {}
}

public struct PitchState: Equatable {
    public var note: Int?
    public var cents: Double
    public var frequency: Double
    public var clarity: Double
    public var level: Double
    public var inTune: Bool
    public var listening: Bool
    public var string: Int?

    public var noteName: String? { note.map(NoteName.name(from:)) }

    public init(
        note: Int? = nil,
        cents: Double = 0,
        frequency: Double = 0,
        clarity: Double = 0,
        level: Double = -.infinity,
        inTune: Bool = false,
        listening: Bool = true,
        string: Int? = nil
    ) {
        self.note = note
        self.cents = cents
        self.frequency = frequency
        self.clarity = clarity
        self.level = level
        self.inTune = inTune
        self.listening = listening
        self.string = string
    }

    public static let idle = PitchState()
}

public struct PitchTracker {
    public private(set) var config: PitchTrackerConfig
    public private(set) var tuning: Tuning?
    public private(set) var state = PitchState.idle

    private struct Target: Equatable {
        var note: Int
        var frequency: Double
        var string: Int?
    }

    private var recent: [Double] = []
    private var pending: (frequency: Double, frames: Int, since: TimeInterval)?
    private var target: Target?
    private var smoothedCents = 0.0
    private var lastAccepted: TimeInterval = 0
    private var now: TimeInterval = 0

    public init(config: PitchTrackerConfig = PitchTrackerConfig(), tuning: Tuning? = nil) {
        self.config = config
        self.tuning = tuning
    }

    public mutating func setTuning(_ tuning: Tuning?) {
        self.tuning = tuning
        reset()
    }

    public mutating func reset() {
        recent.removeAll()
        pending = nil
        target = nil
        smoothedCents = 0
        lastAccepted = 0
        now = 0
        state = .idle
    }

    public mutating func process(_ samples: [Float], sampleRate: Double) -> PitchState {
        guard sampleRate.isFinite, sampleRate > 0, !samples.isEmpty else { return state }
        now += Double(samples.count) / sampleRate
        let level = Self.levelDBFS(samples)

        guard level >= config.levelFloor,
              let estimate = PitchEstimator.estimate(
                  samples, sampleRate: sampleRate, range: config.frequencyRange
              ),
              estimate.clarity >= config.minClarity
        else {
            return publishSilence(level: level)
        }

        guard let frequency = accept(estimate.frequency) else {
            state.level = level
            return state
        }
        lastAccepted = now

        let target = resolveTarget(near: frequency)
        let cents = Self.cents(frequency, target.frequency)
        if target != self.target {
            smoothedCents = cents
            self.target = target
        } else {
            smoothedCents += config.smoothing * (cents - smoothedCents)
        }

        state = PitchState(
            note: target.note,
            cents: smoothedCents,
            frequency: target.frequency * pow(2, smoothedCents / 1_200),
            clarity: estimate.clarity,
            level: level,
            inTune: abs(smoothedCents) <= config.inTuneCents,
            listening: false,
            string: target.string
        )
        return state
    }


    private mutating func accept(_ frequency: Double) -> Double? {
        if let median = median(of: recent),
           abs(Self.cents(frequency, median)) > config.outlierCents {
            if let current = pending {
                let concordant = abs(Self.cents(frequency, current.frequency)) <= config.outlierCents
                pending = (frequency, concordant ? current.frames + 1 : 1, current.since)
            } else {
                pending = (frequency, 1, now)
            }
            guard let pending else { return nil }
            let confirmed = pending.frames >= config.confirmFrames
                || now - pending.since >= config.confirmDuration
            guard confirmed else { return nil }
            recent.removeAll()
        }
        pending = nil

        recent.append(frequency)
        if recent.count > max(1, config.medianLength) {
            recent.removeFirst(recent.count - config.medianLength)
        }
        return median(of: recent)
    }

    private func median(of values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let middle = sorted.count / 2
        return sorted.count.isMultiple(of: 2)
            ? (sorted[middle - 1] + sorted[middle]) / 2
            : sorted[middle]
    }


    private func resolveTarget(near frequency: Double) -> Target {
        let chromatic = Int((69 + 12 * log2(frequency / 440)).rounded())
        let note = Target(note: chromatic, frequency: Self.frequency(for: chromatic), string: nil)
        guard let tuning, !tuning.stringPitches.isEmpty else { return note }

        if let index = target?.string, tuning.stringPitches.indices.contains(index) {
            let pitch = tuning.stringPitches[index]
            let reference = Self.frequency(for: pitch)
            if abs(Self.cents(frequency, reference)) <= config.stringReleaseCents {
                return Target(note: pitch, frequency: reference, string: index)
            }
        }

        var nearest: Target?
        var nearestCents = Double.infinity
        for (index, pitch) in tuning.stringPitches.enumerated() {
            let reference = Self.frequency(for: pitch)
            let distance = abs(Self.cents(frequency, reference))
            guard distance <= config.stringWindowCents, distance < nearestCents else { continue }
            nearestCents = distance
            nearest = Target(note: pitch, frequency: reference, string: index)
        }
        return nearest ?? note
    }

    // MARK: - Silence, release, and hold

    private mutating func publishSilence(level: Double) -> PitchState {
        pending = nil
        if target != nil, now - lastAccepted <= config.holdDuration {
            state.level = level
            return state
        }
        recent.removeAll()
        target = nil
        smoothedCents = 0
        state = PitchState(level: level)
        return state
    }

    // MARK: - Conversions

    private static func cents(_ frequency: Double, _ reference: Double) -> Double {
        guard frequency > 0, reference > 0 else { return 0 }
        return 1_200 * log2(frequency / reference)
    }

    private static func frequency(for pitch: Int) -> Double {
        440 * pow(2, Double(pitch - 69) / 12)
    }

    private static func levelDBFS(_ samples: [Float]) -> Double {
        var sum = 0.0
        for value in samples { sum += Double(value) * Double(value) }
        let rms = (sum / Double(samples.count)).squareRoot()
        return rms > 0 ? 20 * log10(rms) : -.infinity
    }
}

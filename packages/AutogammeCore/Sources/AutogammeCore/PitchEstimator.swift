import Foundation

/// Estimates the fundamental frequency of one audio frame with a normalized
/// YIN autocorrelation. `clarity` is the normalized peak value, from 0 (noise)
/// to 1 (periodic signal).
public enum PitchEstimator {
    public struct Estimate: Equatable {
        public var frequency: Double
        public var clarity: Double

        public init(frequency: Double, clarity: Double) {
            self.frequency = frequency
            self.clarity = clarity
        }
    }

    public static func estimate(
        _ samples: [Float],
        sampleRate: Double,
        range: ClosedRange<Double>
    ) -> Estimate? {
        guard sampleRate.isFinite, sampleRate >= 8_000,
              range.lowerBound > 0, range.upperBound > range.lowerBound else { return nil }

        let minLag = max(2, Int((sampleRate / range.upperBound).rounded(.down)))
        let maxLag = Int((sampleRate / range.lowerBound).rounded(.up))
        let support = samples.count - (maxLag + 1)
        guard maxLag > minLag + 1, support >= maxLag else { return nil }

        var sum = 0.0
        for value in samples { sum += Double(value) }
        let mean = sum / Double(samples.count)
        var centered = [Double](repeating: 0, count: samples.count)
        for index in samples.indices {
            centered[index] = Double(samples[index]) - mean
        }

        var nsdf = [Double](repeating: 0, count: maxLag + 2)
        centered.withUnsafeBufferPointer { buffer in
            guard let base = buffer.baseAddress else { return }
            for lag in (minLag - 1)...(maxLag + 1) {
                var difference = 0.0
                var energy = 0.0
                for index in 0..<support {
                    let current = base[index]
                    let shifted = base[index + lag]
                    let delta = current - shifted
                    difference += delta * delta
                    energy += current * current + shifted * shifted
                }
                nsdf[lag] = energy > 0 ? 1 - difference / energy : 0
            }
        }

        var peakLag = minLag
        var peak = -Double.infinity
        for lag in minLag...maxLag where nsdf[lag] > peak {
            peak = nsdf[lag]
            peakLag = lag
        }
        guard peak > 0 else { return nil }

        let floor = peak * 0.9
        var chosen = peakLag
        for lag in (minLag + 1)..<maxLag
        where nsdf[lag] >= floor && nsdf[lag] >= nsdf[lag - 1] && nsdf[lag] >= nsdf[lag + 1] {
            chosen = lag
            break
        }

        let left = nsdf[chosen - 1]
        let center = nsdf[chosen]
        let right = nsdf[chosen + 1]
        let curvature = left - 2 * center + right
        let delta = curvature == 0 ? 0 : min(max(0.5 * (left - right) / curvature, -0.5), 0.5)
        let lag = Double(chosen) + delta
        guard lag > 0 else { return nil }

        let clarity = min(max(center - 0.25 * (left - right) * delta, 0), 1)
        return Estimate(frequency: sampleRate / lag, clarity: clarity)
    }
}

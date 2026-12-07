import Foundation

/// Estimation de hauteur d'une trame, sans mémoire : ni lissage ni décision,
/// seulement « quelle fréquence et à quel point est-elle périodique ».
///
/// Retrait de la composante continue, puis autocorrélation normalisée
/// (différence quadratique normalisée de YIN) : la clarté vaut 1 pour un signal
/// exactement périodique et chute vers 0 pour du bruit.
///
/// Pas de fenêtre de Hann ici, contrairement à l'idée de départ : appliquée aux
/// données corrélées, elle déplace le pic d'autocorrélation de +5 cents à
/// 110 Hz et jusqu'à +10 cents à 82 Hz, ce qui rendrait la zone verte à
/// ±5 cents inatteignable. Mesuré sur sinus synthétique : 0,00 cent sans
/// fenêtre, +5,47 cents avec.
public enum PitchEstimator {
    public struct Estimate: Equatable {
        /// Fréquence estimée, en Hz.
        public var frequency: Double
        /// Hauteur du pic d'autocorrélation, entre 0 et 1.
        public var clarity: Double

        public init(frequency: Double, clarity: Double) {
            self.frequency = frequency
            self.clarity = clarity
        }
    }

    /// Fréquence et clarté d'une trame, `nil` si aucune période exploitable.
    ///
    /// - Parameters:
    ///   - samples: échantillons mono de la trame.
    ///   - sampleRate: fréquence d'échantillonnage, en Hz.
    ///   - range: plage de recherche, en Hz.
    public static func estimate(
        _ samples: [Float],
        sampleRate: Double,
        range: ClosedRange<Double>
    ) -> Estimate? {
        guard sampleRate.isFinite, sampleRate >= 8_000,
              range.lowerBound > 0, range.upperBound > range.lowerBound else { return nil }

        let minLag = max(2, Int((sampleRate / range.upperBound).rounded(.down)))
        let maxLag = Int((sampleRate / range.lowerBound).rounded(.up))
        // Support commun à tous les décalages, plus un cran de marge de chaque
        // côté pour l'interpolation parabolique du pic.
        let support = samples.count - (maxLag + 1)
        guard maxLag > minLag + 1, support >= maxLag else { return nil }

        // Retrait de la composante continue, sans fenêtre : voir l'entête.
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

        // Un signal riche en harmoniques présente aussi un pic à chaque
        // multiple de la période : on garde le premier pic local qui atteint
        // 90 % du maximum, pour ne pas tomber une octave trop bas.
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

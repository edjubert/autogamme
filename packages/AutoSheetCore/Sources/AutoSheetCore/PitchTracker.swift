import Foundation

/// Réglages du suivi de hauteur.
public struct PitchTrackerConfig: Equatable {
    /// Plage de recherche, en Hz : de la corde grave d'une guitare à la aiguë.
    public var frequencyRange: ClosedRange<Double> = 70...400
    /// Niveau RMS minimal, en dBFS : en dessous, la trame est du silence.
    public var levelFloor: Double = -45
    /// Clarté minimale du pic d'autocorrélation.
    public var minClarity: Double = 0.85
    /// Nombre d'estimations gardées pour le filtre médian.
    public var medianLength: Int = 5
    /// Écart maximal à la médiane avant rejet d'une estimation, en cents.
    public var outlierCents: Double = 50
    /// Poids de la nouvelle mesure dans le lissage exponentiel des cents.
    public var smoothing: Double = 0.3
    /// Nombre de trames concordantes exigées avant de changer de note.
    public var confirmFrames: Int = 3
    /// Désaccord persistant au-delà duquel la note change, en secondes.
    public var confirmDuration: TimeInterval = 0.25
    /// Maintien de la dernière note après extinction du son, en secondes.
    public var holdDuration: TimeInterval = 0.5
    /// Fenêtre d'accrochage à une corde à vide, en cents.
    public var stringWindowCents: Double = 50
    /// Écart au-delà duquel la corde suivie est lâchée, en cents.
    public var stringReleaseCents: Double = 65
    /// Tolérance « en accord », en cents.
    public var inTuneCents: Double = 5

    public init() {}
}

/// État publié par `PitchTracker`, une valeur par trame analysée.
public struct PitchState: Equatable {
    /// Hauteur MIDI visée : note tempérée, ou corde à vide en mode accordage.
    public var note: Int?
    /// Écart lissé à la note visée, en cents.
    public var cents: Double
    /// Fréquence lissée, en Hz.
    public var frequency: Double
    /// Clarté de la dernière estimation retenue, entre 0 et 1.
    public var clarity: Double
    /// Niveau d'entrée de la trame, en dBFS.
    public var level: Double
    /// Vrai quand l'écart reste dans la tolérance d'accord.
    public var inTune: Bool
    /// Vrai quand aucune note stable n'est suivie.
    public var listening: Bool
    /// Index de la corde à vide accrochée, en mode accordage uniquement.
    public var string: Int?

    /// Nom affichable de la note visée (« A2 »), `nil` en écoute.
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

    /// État de repos : rien d'entendu.
    public static let idle = PitchState()
}

/// Suivi de hauteur stable, sans couche audio : une trame d'échantillons entre,
/// un état consolidé sort.
///
/// Chaîne de traitement : estimation par autocorrélation, seuil de niveau et de
/// clarté, filtre médian sur les dernières estimations valides, rejet des écarts
/// aberrants, accrochage éventuel à une corde à vide, lissage des cents, puis
/// hystérésis de note avec maintien après extinction. Le temps est déduit du
/// nombre d'échantillons consommés, donc l'appelant n'a pas d'horloge à fournir.
///
/// Le type n'est pas synchronisé : un seul fil doit l'appeler, l'appelant
/// protège l'accès s'il change d'accordage depuis un autre fil.
public struct PitchTracker {
    public private(set) var config: PitchTrackerConfig
    /// Accordage de référence, `nil` pour un mode chromatique.
    public private(set) var tuning: Tuning?
    /// Dernier état produit, aussi renvoyé par `process`.
    public private(set) var state = PitchState.idle

    /// Note ou corde suivie : l'unité à laquelle l'hystérésis s'applique.
    private struct Target: Equatable {
        var note: Int
        var frequency: Double
        var string: Int?
    }

    /// Fréquences retenues pour le filtre médian, dans l'ordre d'arrivée.
    private var recent: [Double] = []
    /// Fréquence et date du désaccord en cours, en attente de confirmation.
    private var pending: (frequency: Double, frames: Int, since: TimeInterval)?
    private var target: Target?
    private var smoothedCents = 0.0
    private var lastAccepted: TimeInterval = 0
    private var now: TimeInterval = 0

    public init(config: PitchTrackerConfig = PitchTrackerConfig(), tuning: Tuning? = nil) {
        self.config = config
        self.tuning = tuning
    }

    /// Change l'accordage de référence et repart d'un état propre.
    public mutating func setTuning(_ tuning: Tuning?) {
        self.tuning = tuning
        reset()
    }

    /// Oublie tout l'historique : la prochaine trame repart de zéro.
    public mutating func reset() {
        recent.removeAll()
        pending = nil
        target = nil
        smoothedCents = 0
        lastAccepted = 0
        now = 0
        state = .idle
    }

    /// Analyse une trame et renvoie l'état consolidé.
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
            // Désaccord pas encore confirmé : on garde la note affichée et on
            // rafraîchit seulement le niveau, seule mesure de la trame.
            state.level = level
            return state
        }
        lastAccepted = now

        let target = resolveTarget(near: frequency)
        let cents = Self.cents(frequency, target.frequency)
        if target != self.target {
            // Nouvelle cible : le lissage repart de la mesure, sinon les cents
            // glisseraient depuis l'ancienne note.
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

    // MARK: - Filtre médian et rejet des aberrations

    /// Ajoute une estimation à la fenêtre médiane, ou la rejette si elle
    /// s'écarte de la fenêtre sans confirmation. Renvoie la fréquence filtrée.
    private mutating func accept(_ frequency: Double) -> Double? {
        if let median = median(of: recent),
           abs(Self.cents(frequency, median)) > config.outlierCents {
            // Un saut isolé est une aberration. Des sauts concordants ou un
            // désaccord qui dure sont un vrai changement de note : la fenêtre
            // repart alors de la nouvelle région.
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

    // MARK: - Cible : note tempérée ou corde à vide

    private func resolveTarget(near frequency: Double) -> Target {
        let chromatic = Int((69 + 12 * log2(frequency / 440)).rounded())
        let note = Target(note: chromatic, frequency: Self.frequency(for: chromatic), string: nil)
        guard let tuning, !tuning.stringPitches.isEmpty else { return note }

        // La corde suivie reste accrochée un peu au-delà de la fenêtre, sinon
        // l'affichage saute de « A2 +52 » à « A#2 -48 » au moindre dépassement.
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

    // MARK: - Silence, extinction et maintien

    /// Silence ou signal inexploitable : la note tient `holdDuration`, puis
    /// l'état retombe en écoute sans note.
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

import AVFoundation
import AutogammeCore
import Foundation

/// Accordeur iOS : session `.record`, tap audio en trames fixes, et toute la
/// décision confiée au `PitchTracker` partagé avec l'app macOS.
@MainActor
final class PitchDetector: ObservableObject {
    enum State: Equatable {
        case idle
        case awaitingPermission
        case running
        case failed(String)
    }

    /// Dernier état publié par le suivi de hauteur.
    @Published private(set) var reading = PitchState.idle
    @Published private(set) var state: State = .idle

    private var captureID: UUID?
    private var engine: AVAudioEngine?
    private var observer: NSObjectProtocol?
    private var collector: PitchFrameCollector?
    private var tuning: Tuning?

    /// Accordage de référence : les hauteurs sont accrochées à ses cordes à vide.
    func setTuning(_ tuning: Tuning?) {
        self.tuning = tuning
        collector?.setTuning(tuning)
        reading = .idle
    }

    func start() {
        guard captureID == nil else { return }
        let id = UUID()
        captureID = id
        state = .awaitingPermission

        AVAudioApplication.requestRecordPermission { [weak self] granted in
            Task { @MainActor [weak self] in
                guard let self, self.captureID == id else { return }
                if granted {
                    self.startEngine(id: id)
                } else {
                    self.fail("Autorise le microphone dans Réglages > Autogamme > Microphone.")
                }
            }
        }
    }

    func stop() {
        captureID = nil
        if let observer {
            NotificationCenter.default.removeObserver(observer)
            self.observer = nil
        }
        if let engine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
            self.engine = nil
        }
        let session = AVAudioSession.sharedInstance()
        try? session.setActive(false, options: [.notifyOthersOnDeactivation])
        collector = nil
        reading = .idle
        state = .idle
    }

    private func fail(_ message: String) {
        stop()
        state = .failed(message)
    }

    private func startEngine(id: UUID) {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.record, mode: .default, options: [])
            try session.setPreferredIOBufferDuration(0.005)
            try session.setActive(true)
        } catch {
            fail("Configuration audio impossible. \(error.localizedDescription)")
            return
        }

        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.inputFormat(forBus: 0)
        guard format.channelCount > 0,
              format.sampleRate.isFinite, format.sampleRate >= 8_000,
              format.commonFormat == .pcmFormatFloat32 else {
            fail("Aucune entrée micro exploitable (le simulateur n'en fournit pas).")
            return
        }

        let collector = PitchFrameCollector(sampleRate: format.sampleRate, tuning: tuning)
        installTap(on: input, format: format, collector: collector, id: id)
        self.collector = collector
        self.engine = engine
        observer = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: session,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.captureID == id, self.engine?.isRunning == false else { return }
                self.fail("L'entrée audio a changé. Relance l'accordeur.")
            }
        }

        do {
            try engine.start()
            state = .running
        } catch {
            fail("Démarrage du micro impossible. \(error.localizedDescription)")
        }
    }

    private nonisolated func installTap(
        on input: AVAudioInputNode, format: AVAudioFormat, collector: PitchFrameCollector, id: UUID
    ) {
        input.installTap(onBus: 0, bufferSize: collector.bufferSize, format: format) { [weak self] buffer, _ in
            collector.consume(buffer) { pitch in
                // Le suivi publie à chaque trame (85 ms) : la stabilité vient du
                // lissage, plus d'un garde-fou de publication ici.
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.captureID == id, self.reading != pitch else { return }
                    self.reading = pitch
                }
            }
        }
    }
}

/// Accumule les buffers du tap en trames fixes, puis les confie au suivi partagé.
/// Seul le fil audio appelle `consume` ; l'accordage peut changer depuis l'UI.
final class PitchFrameCollector: @unchecked Sendable {
    /// 85 ms à 48 kHz : assez pour cinq périodes de la corde la plus grave.
    private static let frameCount = 4_096

    let bufferSize = AVAudioFrameCount(frameCount)

    private let sampleRate: Double
    private let lock = NSLock()
    private var tracker: PitchTracker
    private var samples = [Float](repeating: 0, count: frameCount)
    private var filled = 0

    init(sampleRate: Double, tuning: Tuning?) {
        self.sampleRate = sampleRate
        tracker = PitchTracker(tuning: tuning)
    }

    func setTuning(_ tuning: Tuning?) {
        lock.lock()
        defer { lock.unlock() }
        tracker.setTuning(tuning)
    }

    func consume(_ buffer: AVAudioPCMBuffer, onPitch: (PitchState) -> Void) {
        guard let channel = buffer.floatChannelData?[0] else { return }
        let stride = buffer.stride
        for index in 0..<Int(buffer.frameLength) {
            samples[filled] = channel[index * stride]
            filled += 1
            if filled == Self.frameCount {
                filled = 0
                onPitch(analyse())
            }
        }
    }

    private func analyse() -> PitchState {
        lock.lock()
        defer { lock.unlock() }
        return tracker.process(samples, sampleRate: sampleRate)
    }
}

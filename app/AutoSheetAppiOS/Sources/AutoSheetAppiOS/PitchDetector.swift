import AVFoundation
import Accelerate
import AutoSheetCore
import Foundation

struct PitchReading: Equatable {
    let frequency: Double

    var midi: Double { 69 + 12 * log2(frequency / 440) }
    var noteName: String { NoteName.name(from: Int(midi.rounded())) }
    var cents: Double { 100 * (midi - midi.rounded()) }
}

/// Accordeur iOS : session `.record`, FFT vDSP et note la plus probable.
@MainActor
final class PitchDetector: ObservableObject {
    enum State: Equatable {
        case idle
        case awaitingPermission
        case running
        case failed(String)
    }

    @Published private(set) var reading: PitchReading?
    @Published private(set) var state: State = .idle

    private var captureID: UUID?
    private var engine: AVAudioEngine?
    private var observer: NSObjectProtocol?
    private var lastPublish: TimeInterval = 0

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
                    self.fail("Autorise le microphone dans Réglages > AutoSheet > Microphone.")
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
        reading = nil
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
        guard let analyzer = PitchAnalysis(sampleRate: format.sampleRate) else {
            fail("Impossible d'initialiser l'analyse audio.")
            return
        }

        installTap(on: input, format: format, analyzer: analyzer, id: id)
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
        on input: AVAudioInputNode, format: AVAudioFormat, analyzer: PitchAnalysis, id: UUID
    ) {
        input.installTap(onBus: 0, bufferSize: analyzer.bufferSize, format: format) { [weak self] buffer, _ in
            analyzer.consume(buffer) { reading in
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.captureID == id else { return }
                    // Publication limitée : changement de note, 2 cents d'écart
                    // ou 150 ms depuis la dernière valeur.
                    let now = Date().timeIntervalSinceReferenceDate
                    let noteChanged = self.reading?.noteName != reading?.noteName
                    let centsDelta = abs((self.reading?.cents ?? 0) - (reading?.cents ?? 0))
                    if !noteChanged, centsDelta < 2, now - self.lastPublish < 0.15 {
                        return
                    }
                    self.lastPublish = now
                    if self.reading != reading {
                        self.reading = reading
                    }
                }
            }
        }
    }
}

/// État de calcul propre au tap audio : fenêtrage Hann et FFT réelle 4096 points.
final class PitchAnalysis {
    private static let log2Size = vDSP_Length(12)
    private static let size = 1 << log2Size

    let bufferSize = AVAudioFrameCount(size)

    private let sampleRate: Double
    private let fftSetup: FFTSetup
    private let window: [Float]
    private var samples = [Float](repeating: 0, count: size)
    private var real = [Float](repeating: 0, count: size / 2)
    private var imaginary = [Float](repeating: 0, count: size / 2)
    private var magnitudes = [Float](repeating: 0, count: size / 2)
    private var sampleCount = 0

    init?(sampleRate: Double) {
        guard sampleRate.isFinite, sampleRate >= 8_000,
              let setup = vDSP_create_fftsetup(Self.log2Size, FFTRadix(kFFTRadix2)) else { return nil }
        self.sampleRate = sampleRate
        fftSetup = setup
        var window = [Float](repeating: 0, count: Self.size)
        vDSP_hann_window(&window, vDSP_Length(Self.size), Int32(vDSP_HANN_NORM))
        self.window = window
    }

    deinit {
        vDSP_destroy_fftsetup(fftSetup)
    }

    func consume(_ buffer: AVAudioPCMBuffer, onReading: (PitchReading?) -> Void) {
        guard let channel = buffer.floatChannelData?[0] else { return }
        let stride = buffer.stride
        for index in 0..<Int(buffer.frameLength) {
            samples[sampleCount] = channel[index * stride]
            sampleCount += 1
            if sampleCount == Self.size {
                sampleCount = 0
                onReading(estimatePitch())
            }
        }
    }

    private func estimatePitch() -> PitchReading? {
        var rms: Float = 0
        vDSP_rmsqv(samples, 1, &rms, vDSP_Length(Self.size))
        guard rms.isFinite, rms >= 0.001 else { return nil }

        // La FFT réelle vDSP attend les échantillons pairs et impairs séparés.
        for index in real.indices {
            let even = index * 2
            let odd = even + 1
            real[index] = samples[even] * window[even]
            imaginary[index] = samples[odd] * window[odd]
        }
        real.withUnsafeMutableBufferPointer { real in
            imaginary.withUnsafeMutableBufferPointer { imaginary in
                var split = DSPSplitComplex(realp: real.baseAddress!, imagp: imaginary.baseAddress!)
                vDSP_fft_zrip(fftSetup, &split, 1, Self.log2Size, FFTDirection(FFT_FORWARD))
                vDSP_zvabs(&split, 1, &magnitudes, 1, vDSP_Length(magnitudes.count))
            }
        }

        let binWidth = sampleRate / Double(Self.size)
        let minBin = max(1, Int(45 / binWidth))
        let maxBin = min(magnitudes.count - 2, Int(1500 / binWidth))
        guard minBin < maxBin else { return nil }

        var peakBin = minBin
        var sum: Float = 0
        for bin in minBin...maxBin {
            sum += magnitudes[bin]
            if magnitudes[bin] > magnitudes[peakBin] {
                peakBin = bin
            }
        }
        let peak = magnitudes[peakBin]
        let mean = sum / Float(maxBin - minBin + 1)
        guard peak > 6 * mean else { return nil }

        let peakPosition = interpolatedBin(peakBin)
        // Une corde peut produire une harmonique plus forte que la fondamentale.
        for bin in minBin..<peakBin where magnitudes[bin] >= 0.15 * peak {
            guard magnitudes[bin] > magnitudes[bin - 1], magnitudes[bin] >= magnitudes[bin + 1] else {
                continue
            }
            let position = interpolatedBin(bin)
            let harmonic = (peakPosition / position).rounded()
            if (2...4).contains(harmonic), abs(peakPosition - harmonic * position) <= 1 {
                return PitchReading(frequency: position * binWidth)
            }
        }
        return PitchReading(frequency: peakPosition * binWidth)
    }

    private func interpolatedBin(_ bin: Int) -> Double {
        let left = log(Double(max(magnitudes[bin - 1], .leastNormalMagnitude)))
        let center = log(Double(magnitudes[bin]))
        let right = log(Double(max(magnitudes[bin + 1], .leastNormalMagnitude)))
        let curvature = left - 2 * center + right
        let delta = curvature == 0 ? 0 : 0.5 * (left - right) / curvature
        return Double(bin) + min(max(delta, -0.5), 0.5)
    }
}

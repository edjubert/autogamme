import AVFoundation
import Accelerate
import Foundation

/// Détecteur de hauteur en temps réel : AVAudioEngine + FFT (vDSP).
final class PitchDetector: ObservableObject {
    @Published var frequency: Double = 0
    @Published var noteName: String = "--"
    @Published var cents: Double = 0
    @Published var isRunning = false

    private let engine = AVAudioEngine()
    private let bufferSize = 4096
    private var fftSetup: FFTSetup?
    private var log2n = vDSP_Length(0)

    func start() {
        guard !isRunning else { return }
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        log2n = vDSP_Length(log2(Double(bufferSize)))
        fftSetup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2))
        input.installTap(onBus: 0, bufferSize: AVAudioFrameCount(bufferSize), format: format) { [weak self] buffer, _ in
            self?.process(buffer: buffer, sampleRate: format.sampleRate)
        }
        do {
            try engine.start()
            isRunning = true
        } catch {
            print("AVAudioEngine: \(error.localizedDescription)")
        }
    }

    func stop() {
        guard isRunning else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        isRunning = false
    }

    private func process(buffer: AVAudioPCMBuffer, sampleRate: Double) {
        guard let fftSetup, let channel = buffer.floatChannelData?[0] else { return }
        let n = Int(buffer.frameLength)
        guard n == bufferSize else { return }
        var real = [Float](repeating: 0, count: n)
        var imag = [Float](repeating: 0, count: n)
        var window = [Float](repeating: 0, count: n)
        vDSP_hann_window(&window, vDSP_Length(n), Int32(vDSP_HANN_NORM))
        vDSP_vmul(channel, 1, window, 1, &real, 1, vDSP_Length(n))
        real.withUnsafeMutableBufferPointer { realPtr in
            imag.withUnsafeMutableBufferPointer { imagPtr in
                var split = DSPSplitComplex(realp: realPtr.baseAddress!, imagp: imagPtr.baseAddress!)
                vDSP_fft_zrip(fftSetup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                var magnitudes = [Float](repeating: 0, count: n / 2)
                vDSP_zvabs(&split, 1, &magnitudes, 1, vDSP_Length(n / 2))
                analyze(magnitudes: magnitudes, sampleRate: sampleRate, n: n)
            }
        }
    }

    private func analyze(magnitudes: [Float], sampleRate: Double, n: Int) {
        let minBin = max(1, Int(60.0 * Double(n) / sampleRate))
        let maxBin = min(n / 2 - 2, Int(1500.0 * Double(n) / sampleRate))
        guard minBin < maxBin else { return }
        var peakBin = minBin
        var peak: Float = magnitudes[minBin]
        for bin in minBin...maxBin where magnitudes[bin] > peak {
            peak = magnitudes[bin]
            peakBin = bin
        }
        guard peak > 0 else { return }
        // Interpolation parabolique autour du pic pour affiner la fréquence.
        let left = magnitudes[peakBin - 1]
        let center = magnitudes[peakBin]
        let right = magnitudes[peakBin + 1]
        let denominator = left - 2 * center + right
        let delta = denominator != 0 ? 0.5 * (left - right) / denominator : 0
        let frequency = (Double(peakBin) + Double(delta)) * sampleRate / Double(n)
        let midi = 69 + 12 * log2(frequency / 440)
        let rounded = midi.rounded()
        DispatchQueue.main.async {
            self.frequency = frequency
            self.noteName = NoteName.name(from: Int(rounded))
            self.cents = 100 * (midi - rounded)
        }
    }
}

import AVFoundation
import Combine

/// Plays a short equal-tempered tone for a MIDI note, used as a tuning reference.
@MainActor
final class NotePlayer: ObservableObject {
    @Published private(set) var playingMidi: Int?

    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private let sampleRate: Double = 44_100
    private var stopTask: Task<Void, Never>?

    init() {
        engine.attach(node)
        if let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1) {
            engine.connect(node, to: engine.mainMixerNode, format: format)
        }
        engine.prepare()
    }

    /// Equal-tempered frequency with A4 = 440 Hz.
    nonisolated static func frequency(forMidi midi: Int) -> Double {
        440 * pow(2, (Double(midi) - 69) / 12)
    }

    func play(midi: Int, duration: TimeInterval = 1.5) {
        guard (0...127).contains(midi),
              let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1)
        else { return }
        if !engine.isRunning {
            do {
                try engine.start()
            } catch {
                return
            }
        }
        guard let buffer = Self.makeBuffer(midi: midi, duration: duration, format: format) else {
            return
        }
        node.stop()
        node.scheduleBuffer(buffer, at: nil, options: .interrupts)
        node.play()
        playingMidi = midi
        stopTask?.cancel()
        stopTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            guard !Task.isCancelled else { return }
            self?.playingMidi = nil
        }
    }

    func stop() {
        stopTask?.cancel()
        stopTask = nil
        node.stop()
        playingMidi = nil
    }

    /// A plucked-string-like tone: fundamental plus two quiet harmonics and a
    /// short fade-in and fade-out to avoid clicks.
    private nonisolated static func makeBuffer(
        midi: Int,
        duration: TimeInterval,
        format: AVAudioFormat
    ) -> AVAudioPCMBuffer? {
        let frameCount = AVAudioFrameCount(duration * format.sampleRate)
        guard frameCount > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount),
              let channel = buffer.floatChannelData?[0]
        else { return nil }

        buffer.frameLength = frameCount
        let frequency = frequency(forMidi: midi)
        let sampleRate = format.sampleRate
        let attack = 0.01
        let release = 0.35

        for frame in 0..<Int(frameCount) {
            let time = Double(frame) / sampleRate
            let attackGain = min(1, time / attack)
            let releaseGain = min(1, max(0, (duration - time) / release))
            let envelope = attackGain * releaseGain
            let phase = 2 * Double.pi * frequency * time
            let signal = sin(phase) + 0.35 * sin(2 * phase) + 0.15 * sin(3 * phase)
            channel[frame] = Float(0.22 * signal * envelope)
        }
        return buffer
    }
}

import AVFoundation
import Foundation

/// Source sonore de la lecture : piste d'origine ou rendu MIDI.
enum PlaybackSource: String, CaseIterable, Identifiable {
    case audio = "Audio original"
    case midi = "MIDI (bip)"
    var id: String { rawValue }
}

/// Lecteur d'un morceau : audio d'origine (AVAudioPlayer) ou MIDI (AVMIDIPlayer).
@MainActor
final class Player: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published private(set) var isPlaying = false
    @Published private(set) var currentTime: Double = 0
    @Published private(set) var duration: Double = 0
    @Published private(set) var errorMessage: String?
    @Published private(set) var source: PlaybackSource = .audio
    @Published private(set) var midiAvailable = false

    private var audioPlayer: AVAudioPlayer?
    private var midiPlayer: AVMIDIPlayer?
    private var timer: Timer?
    private var sessionConfigured = false

    func load(audioURL: URL?, midiURL: URL?) {
        unload()
        configureSession()

        if let audioURL {
            do {
                let player = try AVAudioPlayer(contentsOf: audioURL)
                guard player.duration.isFinite, player.duration > 0, player.prepareToPlay() else {
                    errorMessage = "Le fichier audio est illisible."
                    return
                }
                player.delegate = self
                audioPlayer = player
            } catch {
                errorMessage = "Le fichier audio est illisible. \(error.localizedDescription)"
            }
        } else {
            errorMessage = "Le fichier audio est introuvable."
        }

        if let midiURL, FileManager.default.fileExists(atPath: midiURL.path) {
            do {
                let player = try AVMIDIPlayer(contentsOf: midiURL, soundBankURL: nil)
                player.prepareToPlay()
                midiPlayer = player
                midiAvailable = true
            } catch {
                midiPlayer = nil
                midiAvailable = false
            }
        }
        if source == .midi && !midiAvailable {
            source = .audio
        }
        duration = activeDuration()
    }

    func unload() {
        stopUpdating()
        audioPlayer?.delegate = nil
        audioPlayer?.stop()
        audioPlayer = nil
        midiPlayer?.stop()
        midiPlayer = nil
        midiAvailable = false
        currentTime = 0
        duration = 0
        errorMessage = nil
    }

    /// Change de source sonore et repart du début.
    func setSource(_ newSource: PlaybackSource) {
        guard newSource != source else { return }
        let wasPlaying = isPlaying
        stopActive()
        source = newSource
        duration = activeDuration()
        currentTime = 0
        if wasPlaying {
            toggle()
        }
    }

    func toggle() {
        if isPlaying {
            pauseActive()
            stopUpdating()
            return
        }
        if currentTime >= duration {
            seek(to: 0)
        }
        activateSession()
        switch source {
        case .audio:
            guard let audioPlayer, audioPlayer.play() else {
                errorMessage = "La lecture audio n'a pas pu démarrer."
                return
            }
        case .midi:
            guard let midiPlayer else {
                errorMessage = "Le fichier MIDI est introuvable."
                return
            }
            midiPlayer.play()
        }
        errorMessage = nil
        isPlaying = true
        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] timer in
            guard let self else {
                timer.invalidate()
                return
            }
            MainActor.assumeIsolated {
                self.updatePlaybackPosition()
            }
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func seek(to time: Double) {
        guard time.isFinite else { return }
        let position = min(max(time, 0), duration)
        if position == duration {
            pauseActive()
            stopUpdating()
        }
        switch source {
        case .audio:
            audioPlayer?.currentTime = position
        case .midi:
            midiPlayer?.currentPosition = position
        }
        currentTime = position
    }

    private func activeDuration() -> Double {
        switch source {
        case .audio: audioPlayer?.duration ?? 0
        case .midi: midiPlayer?.duration ?? 0
        }
    }

    private func pauseActive() {
        switch source {
        case .audio:
            audioPlayer?.pause()
            if let audioPlayer { currentTime = audioPlayer.currentTime }
        case .midi:
            // AVMIDIPlayer n'a pas de pause : on stoppe en gardant la position.
            if let midiPlayer {
                currentTime = midiPlayer.currentPosition
                midiPlayer.stop()
            }
        }
    }

    private func stopActive() {
        audioPlayer?.stop()
        midiPlayer?.stop()
        stopUpdating()
    }

    private func updatePlaybackPosition() {
        switch source {
        case .audio:
            guard let audioPlayer else { return }
            if audioPlayer.isPlaying {
                currentTime = audioPlayer.currentTime
            } else {
                stopUpdating()
            }
        case .midi:
            guard let midiPlayer else { return }
            if midiPlayer.isPlaying {
                currentTime = midiPlayer.currentPosition
            } else {
                currentTime = duration
                stopUpdating()
            }
        }
    }

    private func configureSession() {
        guard !sessionConfigured else { return }
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .default)
            sessionConfigured = true
        } catch {
            errorMessage = "Session audio indisponible. \(error.localizedDescription)"
        }
    }

    private func activateSession() {
        guard sessionConfigured else { return }
        try? AVAudioSession.sharedInstance().setActive(true)
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let id = ObjectIdentifier(player)
        Task { @MainActor [weak self] in
            self?.finishPlayback(id: id, error: flag ? nil : "La lecture audio s'est interrompue.")
        }
    }

    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        let id = ObjectIdentifier(player)
        let message = error?.localizedDescription ?? "Le fichier audio ne peut plus être lu."
        Task { @MainActor [weak self] in
            self?.finishPlayback(id: id, error: message)
        }
    }

    private func finishPlayback(id: ObjectIdentifier, error: String?) {
        guard let audioPlayer, ObjectIdentifier(audioPlayer) == id, !audioPlayer.isPlaying else { return }
        if let error {
            errorMessage = error
        } else {
            currentTime = duration
        }
        stopUpdating()
    }

    private func stopUpdating() {
        timer?.invalidate()
        timer = nil
        isPlaying = false
    }
}

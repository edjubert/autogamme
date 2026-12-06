import AVFoundation
import Combine
import Foundation

/// Lecteur audio de la piste d'origine, avec position courante publiée.
@MainActor
final class Player: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published private(set) var isPlaying = false
    @Published private(set) var currentTime: Double = 0
    @Published private(set) var duration: Double = 0
    @Published private(set) var errorMessage: String?

    private var audioPlayer: AVAudioPlayer?
    private var timer: Timer?

    func load(url: URL?) {
        unload()
        guard let url else {
            errorMessage = "Le fichier audio est introuvable."
            return
        }
        do {
            let player = try AVAudioPlayer(contentsOf: url)
            guard player.duration.isFinite, player.duration > 0, player.prepareToPlay() else {
                errorMessage = "Le fichier audio est illisible."
                return
            }
            player.delegate = self
            audioPlayer = player
            duration = player.duration
        } catch {
            errorMessage = "Le fichier audio est illisible. \(error.localizedDescription)"
        }
    }

    func unload() {
        stopUpdating()
        audioPlayer?.delegate = nil
        audioPlayer?.stop()
        audioPlayer = nil
        currentTime = 0
        duration = 0
        errorMessage = nil
    }

    func toggle() {
        guard let audioPlayer else { return }
        if isPlaying {
            audioPlayer.pause()
            currentTime = audioPlayer.currentTime
            stopUpdating()
            return
        }

        if currentTime >= duration {
            seek(to: 0)
        }
        guard audioPlayer.play() else {
            errorMessage = "La lecture audio n’a pas pu démarrer."
            return
        }
        errorMessage = nil
        isPlaying = true
        let timer = Timer(timeInterval: 0.03, repeats: true) { [weak self] timer in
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
        guard let audioPlayer, time.isFinite else { return }
        let position = min(max(time, 0), duration)
        if position == duration {
            audioPlayer.pause()
            stopUpdating()
        }
        audioPlayer.currentTime = position
        currentTime = position
    }

    private func updatePlaybackPosition() {
        guard let audioPlayer else { return }
        if audioPlayer.isPlaying {
            currentTime = audioPlayer.currentTime
        } else {
            stopUpdating()
        }
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let id = ObjectIdentifier(player)
        Task { @MainActor [weak self] in
            self?.finishPlayback(id: id, error: flag ? nil : "La lecture audio s’est interrompue.")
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

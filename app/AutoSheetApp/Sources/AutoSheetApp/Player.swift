import AVFoundation
import Foundation

/// Lecteur audio de la piste d'origine, avec position courante publiée.
final class Player: ObservableObject {
    @Published var isPlaying = false
    @Published var currentTime: Double = 0
    @Published var duration: Double = 0

    private var audioPlayer: AVAudioPlayer?
    private var timer: Timer?

    func load(url: URL) {
        audioPlayer = try? AVAudioPlayer(contentsOf: url)
        audioPlayer?.prepareToPlay()
        duration = audioPlayer?.duration ?? 0
        currentTime = 0
    }

    func toggle() {
        guard let audioPlayer else { return }
        if isPlaying {
            audioPlayer.pause()
            timer?.invalidate()
            isPlaying = false
        } else {
            audioPlayer.play()
            timer = Timer.scheduledTimer(withTimeInterval: 0.03, repeats: true) { [weak self] _ in
                guard let self, let audioPlayer = self.audioPlayer else { return }
                self.currentTime = audioPlayer.currentTime
                if !audioPlayer.isPlaying {
                    self.isPlaying = false
                    self.timer?.invalidate()
                }
            }
            isPlaying = true
        }
    }

    func seek(to time: Double) {
        guard let audioPlayer else { return }
        audioPlayer.currentTime = min(max(time, 0), audioPlayer.duration)
        currentTime = audioPlayer.currentTime
    }

    deinit {
        timer?.invalidate()
    }
}

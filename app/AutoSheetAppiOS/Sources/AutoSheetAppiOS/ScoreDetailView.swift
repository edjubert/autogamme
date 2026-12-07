import SwiftUI

/// Détail d'un morceau : titre, lecture audio/MIDI, partition.
struct ScoreDetailView: View {
    let score: ImportedScore

    @StateObject private var player = Player()

    var body: some View {
        VStack(spacing: 0) {
            playbackBar
            Divider()
            partition
                .accessibilityIdentifier("partition")
        }
        .navigationTitle(score.displayTitle)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            player.load(audioURL: score.audioURL, midiURL: score.playbackURL)
        }
        .onDisappear {
            player.unload()
        }
    }

    private var playbackBar: some View {
        VStack(spacing: 10) {
            HStack(spacing: 16) {
                Button {
                    player.toggle()
                } label: {
                    Image(systemName: player.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                        .font(.system(size: 40))
                }
                .buttonStyle(.plain)
                .disabled(player.duration <= 0)
                .accessibilityLabel(player.isPlaying ? "Pause" : "Lecture")

                VStack(alignment: .leading, spacing: 4) {
                    Slider(
                        value: Binding(
                            get: { player.currentTime },
                            set: { player.seek(to: $0) }
                        ),
                        in: 0...max(player.duration, 0.01)
                    )
                    HStack {
                        Text(Self.timecode(player.currentTime))
                        Spacer()
                        Text(Self.timecode(player.duration))
                    }
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                }
            }

            Picker("Source", selection: Binding(
                get: { player.source },
                set: { player.setSource($0) }
            )) {
                ForEach(PlaybackSource.allCases) { source in
                    Text(source.rawValue).tag(source)
                }
            }
            .pickerStyle(.segmented)
            .disabled(!player.midiAvailable)

            if let error = player.errorMessage {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 12)
    }

    @ViewBuilder
    private var partition: some View {
        if let pdf = score.tabPdfURL {
            PDFFileView(url: pdf)
        } else if let svg = score.partitionSVGURL {
            SVGFileView(url: svg)
        } else {
            ContentUnavailableView(
                "Partition indisponible",
                systemImage: "doc.questionmark",
                description: Text("Ce morceau ne contient ni tablature.pdf ni partition.svg.")
            )
        }
    }

    private static func timecode(_ time: Double) -> String {
        guard time.isFinite, time > 0 else { return "0:00" }
        let seconds = Int(time.rounded(.down))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}

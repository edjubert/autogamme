import AutogammeCore
import SwiftUI

/// Ce que la vue détail montre sous la barre de lecture.
enum ScoreDisplayMode: String, CaseIterable, Identifiable {
    case partition = "Partition"
    case tablature = "Tablature"
    case both = "Les deux"

    var id: String { rawValue }
}

/// Détail d'un morceau : titre, lecture audio/MIDI, partition et tablature.
///
/// La tablature est rendue nativement depuis `tablature.json`, donc elle se
/// redécoupe selon la largeur de la fenêtre au lieu d'être une page A4 réduite.
/// Le mode « Les deux » place les deux vues côte à côte en paysage et l'une
/// sous l'autre en portrait.
struct ScoreDetailView: View {
    let score: ImportedScore

    @StateObject private var player = Player()
    @State private var mode: ScoreDisplayMode = .tablature
    @State private var tabDocument: TabDocument?

    init(score: ImportedScore) {
        self.score = score
        _tabDocument = State(initialValue: score.tabDocument)
    }

    var body: some View {
        GeometryReader { proxy in
            let landscape = proxy.size.width > proxy.size.height
            VStack(spacing: 0) {
                header(landscape: landscape)
                Divider()
                GeometryReader { area in
                    content(size: area.size, landscape: landscape)
                }
            }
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

    // MARK: - Contenu

    @ViewBuilder
    private func content(size: CGSize, landscape: Bool) -> some View {
        switch mode {
        case .partition:
            partitionPane
        case .tablature:
            tablaturePane
        case .both:
            if landscape {
                HStack(spacing: 0) {
                    partitionPane
                    Divider()
                    tablaturePane
                }
            } else {
                VStack(spacing: 0) {
                    partitionPane
                        .frame(height: max(size.height * 0.42, 140))
                    Divider()
                    tablaturePane
                }
            }
        }
    }

    @ViewBuilder
    private var partitionPane: some View {
        Group {
            if let pdf = score.partitionPDFURL {
                PDFFileView(url: pdf)
            } else if let svg = score.partitionSVGURL {
                SVGFileView(url: svg)
            } else {
                unavailable(
                    "Partition indisponible",
                    "Ce morceau ne contient ni partition.pdf ni partition.svg."
                )
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("partition")
    }

    @ViewBuilder
    private var tablaturePane: some View {
        Group {
            if let tabDocument {
                TablatureView(document: tabDocument)
            } else if let pdf = score.tabPdfURL {
                PDFFileView(url: pdf)
            } else {
                unavailable(
                    "Tablature indisponible",
                    "Ce morceau ne contient ni tablature.json ni tablature.pdf."
                )
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("tablature")
    }

    private func unavailable(_ title: String, _ description: String) -> some View {
        ContentUnavailableView(title, systemImage: "doc.questionmark", description: Text(description))
    }

    // MARK: - Barre de lecture

    private func header(landscape: Bool) -> some View {
        VStack(spacing: landscape ? 6 : 10) {
            Picker("Affichage", selection: $mode) {
                ForEach(ScoreDisplayMode.allCases) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("displayMode")

            playbackControls(landscape: landscape)
        }
        .padding(.horizontal)
        .padding(.top, landscape ? 6 : 10)
        .padding(.bottom, landscape ? 6 : 12)
    }

    private func playbackControls(landscape: Bool) -> some View {
        VStack(spacing: landscape ? 4 : 10) {
            HStack(spacing: landscape ? 10 : 16) {
                Button {
                    player.toggle()
                } label: {
                    Image(systemName: player.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                        .font(.system(size: landscape ? 32 : 40))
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

                // En paysage la place manque : la source passe dans un menu.
                if landscape {
                    sourceMenu
                }
            }

            if !landscape {
                sourcePicker
            }

            if let error = player.errorMessage {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var sourcePicker: some View {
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
    }

    private var sourceMenu: some View {
        Menu {
            Picker("Source", selection: Binding(
                get: { player.source },
                set: { player.setSource($0) }
            )) {
                ForEach(PlaybackSource.allCases) { source in
                    Text(source.rawValue).tag(source)
                }
            }
        } label: {
            Image(systemName: player.source == .audio ? "waveform" : "pianokeys")
        }
        .disabled(!player.midiAvailable)
        .accessibilityLabel("Source de lecture")
    }

    private static func timecode(_ time: Double) -> String {
        guard time.isFinite, time > 0 else { return "0:00" }
        let seconds = Int(time.rounded(.down))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}

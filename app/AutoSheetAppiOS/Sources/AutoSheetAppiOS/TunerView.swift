import AutoSheetCore
import SwiftUI

/// Écran 4 : accordeur à partir du micro, avec les accordages du package.
struct TunerView: View {
    @StateObject private var detector = PitchDetector()
    @State private var selectedTuning = Tunings.standard

    /// Le package n'expose aujourd'hui que l'accordage classique.
    private let tunings: [Tuning] = [Tunings.standard]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 24) {
                    reading
                    StringPicker(tunings: tunings, selected: $selectedTuning)
                    strings
                    status
                }
                .padding()
            }
            .navigationTitle("Accordeur")
        }
        .onAppear {
            detector.start()
        }
        .onDisappear {
            detector.stop()
        }
    }

    private var reading: some View {
        VStack(spacing: 12) {
            Text(detector.reading?.noteName ?? "--")
                .font(.system(size: 76, weight: .bold, design: .rounded))
                .foregroundStyle(isInTune ? .green : .primary)
            CentsGauge(cents: detector.reading?.cents)
                .frame(height: 14)
                .padding(.horizontal, 24)
            Text(detector.reading.map { String(format: "%.1f Hz", $0.frequency) } ?? "-- Hz")
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
            Text(detector.reading.map { String(format: "%+.0f cents", $0.cents) } ?? "-- cents")
                .font(.caption.monospacedDigit())
                .foregroundStyle(isInTune ? .green : .secondary)
        }
    }

    private var strings: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(selectedTuning.name)
                .font(.headline)
            HStack(spacing: 12) {
                ForEach(Array(selectedTuning.stringPitches.enumerated()), id: \.offset) { _, pitch in
                    let active = detector.reading.map { Int($0.midi.rounded()) == pitch } ?? false
                    Text(NoteName.name(from: pitch))
                        .font(.callout.monospacedDigit())
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(
                            active ? Color.accentColor.opacity(0.25) : Color.secondary.opacity(0.12),
                            in: Capsule()
                        )
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var status: some View {
        switch detector.state {
        case .idle, .running:
            EmptyView()
        case .awaitingPermission:
            Text("En attente de l'autorisation d'utiliser le microphone.")
                .font(.callout)
                .foregroundStyle(.secondary)
        case .failed(let message):
            VStack(spacing: 8) {
                Text(message)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button("Relancer l'accordeur") {
                    detector.start()
                }
            }
        }
    }

    private var isInTune: Bool {
        guard let reading = detector.reading else { return false }
        return abs(reading.cents) < 10
    }
}

private struct StringPicker: View {
    let tunings: [Tuning]
    @Binding var selected: Tuning

    var body: some View {
        Picker("Accordage", selection: $selected) {
            ForEach(tunings) { tuning in
                Text(tuning.name).tag(tuning)
            }
        }
        .pickerStyle(.menu)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct CentsGauge: View {
    let cents: Double?

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 4)
                    .fill(.gray.opacity(0.25))
                RoundedRectangle(cornerRadius: 4)
                    .fill(.green.opacity(0.5))
                    .frame(width: width / 5)
                    .offset(x: width / 2 - width / 10)
                if let cents {
                    let fraction = min(max((cents + 50) / 100, 0), 1)
                    Rectangle()
                        .fill(.primary)
                        .frame(width: 3, height: geometry.size.height + 8)
                        .offset(x: CGFloat(fraction) * (width - 3), y: -4)
                }
            }
        }
    }
}

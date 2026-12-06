import SwiftUI

@MainActor
struct TunerView: View {
    @EnvironmentObject var store: Store
    @StateObject private var detector = PitchDetector()
    @State private var selectedTuningId: String = Tunings.standard.id

    // Formulaire d'accordage personnalisé
    @State private var newName = ""
    @State private var newPitches: [String] = Tunings.standard.stringPitches.map(NoteName.name)
    @State private var formError = ""

    var body: some View {
        ScrollView {
            tunerContent
                .padding(32)
        }
        .navigationTitle("Accordeur")
        .onAppear {
            let preferredID = store.pendingTuningId ?? store.settings.defaultTuningId
            selectedTuningId = store.tunings.first { $0.id == preferredID }?.id
                ?? store.tunings.first?.id ?? Tunings.standard.id
            store.pendingTuningId = nil
            detector.start()
        }
        .onDisappear {
            detector.stop()
        }
    }

    private var tunerContent: some View {
        let reading = detector.reading
        let inTune = reading.map { abs($0.cents) < 10 } ?? false
        return VStack(spacing: 24) {
            Text(reading?.noteName ?? "--")
                .font(.system(size: 72, weight: .bold, design: .rounded))
                .foregroundStyle(inTune ? .green : .primary)
            CentsGauge(cents: reading?.cents)
                .frame(maxWidth: 320)
                .frame(height: 12)
            Text(reading.map { String(format: "%.1f Hz", $0.frequency) } ?? "-- Hz")
                .font(.caption)
                .foregroundStyle(.secondary)
            switch detector.state {
            case .idle, .running:
                EmptyView()
            case .awaitingPermission:
                Text("En attente de l’autorisation d’utiliser le microphone.")
                    .foregroundStyle(.secondary)
            case .failed(let message):
                Text(message)
                    .foregroundStyle(.secondary)
                Button("Relancer l’accordeur") { detector.start() }
            }

            Picker("Accordage", selection: $selectedTuningId) {
                ForEach(store.tunings) { tuning in
                    Text(tuning.name).tag(tuning.id)
                }
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 480)

            List(store.tunings) { tuning in
                let users = store.generations(usingTuning: tuning.id)
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(tuning.name)
                        if tuning.id == selectedTuningId {
                            Text("sélectionné")
                                .font(.caption2)
                                .foregroundStyle(.white)
                                .padding(.horizontal, 6)
                                .background(.blue, in: Capsule())
                        }
                        Spacer()
                        HStack(spacing: 4) {
                            ForEach(Array(tuning.stringPitches.enumerated()), id: \.offset) { _, pitch in
                                let current = tuning.id == selectedTuningId
                                    && reading?.midi.rounded() == Double(pitch)
                                Text(NoteName.name(from: pitch))
                                    .font(.caption)
                                    .foregroundStyle(current ? Color.accentColor : Color.secondary)
                            }
                        }
                    }
                    if !users.isEmpty {
                        Text("utilisé par : " + users.map(\.manifest.title).joined(separator: ", "))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }
            .frame(height: 140)

            DisclosureGroup("Ajouter un accordage") {
                VStack(alignment: .leading, spacing: 8) {
                    TextField("Nom (ex. Drop D)", text: $newName)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 60))], spacing: 8) {
                        ForEach(0..<6) { index in
                            TextField("Corde \(6 - index)", text: $newPitches[index])
                                .textFieldStyle(.roundedBorder)
                        }
                    }
                    Button("Ajouter") { addTuning() }
                        .disabled(newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if !formError.isEmpty {
                        Text(formError).foregroundStyle(.red).font(.caption)
                    }
                }
                .padding(.top, 8)
            }
        }
    }

    private func addTuning() {
        formError = ""
        var pitches: [Int] = []
        for text in newPitches {
            guard let midi = NoteName.midi(from: text) else {
                formError = "Note invalide : \(text) (format attendu : E2, A#3...)"
                return
            }
            pitches.append(midi)
        }
        guard let tuning = store.addTuning(
            name: newName.trimmingCharacters(in: .whitespacesAndNewlines), pitches: pitches
        ) else { return }
        selectedTuningId = tuning.id
        newName = ""
    }
}

private struct CentsGauge: View {
    let cents: Double?

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            ZStack(alignment: .leading) {
                Rectangle()
                    .fill(.gray.opacity(0.3))
                Rectangle()
                    .fill(.green.opacity(0.6))
                    .frame(width: width / 5)
                    .offset(x: width / 2 - width / 10)
                if let cents {
                    let fraction = min(max((cents + 50) / 100, 0), 1)
                    Rectangle()
                        .fill(.primary)
                        .frame(width: 2, height: geometry.size.height + 6)
                        .offset(x: CGFloat(fraction) * (width - 2), y: -3)
                }
            }
        }
    }
}

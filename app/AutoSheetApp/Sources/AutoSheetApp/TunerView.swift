import SwiftUI

struct TunerView: View {
    @EnvironmentObject var store: Store
    @StateObject private var detector = PitchDetector()
    @State private var selectedTuningId: String = Tunings.standard.id

    // Formulaire d'accordage personnalisé
    @State private var newName = ""
    @State private var newPitches: [String] = Tunings.standard.stringPitches.map(NoteName.name)
    @State private var formError = ""

    var body: some View {
        VStack(spacing: 24) {
            Text(detector.noteName)
                .font(.system(size: 72, weight: .bold, design: .rounded))
                .foregroundStyle(abs(detector.cents) < 10 && detector.isRunning ? .green : .primary)
            CentsGauge(cents: detector.cents)
                .frame(width: 320, height: 12)
            Text(String(format: "%.1f Hz", detector.frequency))
                .font(.caption)
                .foregroundStyle(.secondary)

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
                        Text(tuning.stringPitches.map(NoteName.name).joined(separator: " "))
                            .font(.caption)
                            .foregroundStyle(.secondary)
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
                        .disabled(newName.isEmpty)
                    if !formError.isEmpty {
                        Text(formError).foregroundStyle(.red).font(.caption)
                    }
                }
                .padding(.top, 8)
            }
        }
        .padding(32)
        .navigationTitle("Accordeur")
        .onAppear {
            selectedTuningId = store.pendingTuningId ?? store.settings.defaultTuningId
            store.pendingTuningId = nil
            detector.start()
        }
        .onDisappear {
            detector.stop()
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
        store.addTuning(name: newName, pitches: pitches)
        newName = ""
    }
}

private struct CentsGauge: View {
    let cents: Double

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let clamped = min(max(cents, -50), 50)
            let x = width / 2 + CGFloat(clamped / 50) * (width / 2)
            ZStack(alignment: .leading) {
                Rectangle()
                    .fill(.gray.opacity(0.3))
                Rectangle()
                    .fill(.green.opacity(0.6))
                    .frame(width: width / 5)
                    .offset(x: width / 2 - width / 10)
                Rectangle()
                    .fill(.primary)
                    .frame(width: 2, height: geometry.size.height + 6)
                    .offset(x: x - 1, y: -3)
            }
        }
    }
}

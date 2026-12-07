import AutoSheetCore
import SwiftUI

@MainActor
struct TunerView: View {
    @EnvironmentObject var store: Store
    /// Volontairement non observé ici : seules les sous-vues de lecture
    /// observent le détecteur, pour ne pas re-rendre le formulaire à chaque
    /// mise à jour audio (sinon la saisie des champs est interrompue).
    @State private var detector = PitchDetector()
    @State private var selectedTuningId: String = Tunings.standard.id

    // Formulaire d'accordage personnalisé
    @State private var newName = ""
    @State private var newPitches: [String] = Tunings.standard.stringPitches.map(NoteName.name)
    @State private var formError = ""
    /// Accordage en cours de modification (nil = création).
    @State private var editingTuningId: String?
    @State private var showAddForm = false

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                TunerReadingView(detector: detector)

                HStack(spacing: 12) {
                    Picker("Accordage", selection: $selectedTuningId) {
                        ForEach(store.tunings) { tuning in
                            Text(tuning.name).tag(tuning.id)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 480)
                    Button {
                        resetForm()
                        showAddForm = true
                    } label: {
                        Label("Ajouter un accordage", systemImage: "plus.circle")
                    }
                    .help("Créer un accordage personnalisé")
                }

                List(store.tunings) { tuning in
                    TuningRowView(
                        tuning: tuning,
                        selected: tuning.id == selectedTuningId,
                        usedBy: store.generations(usingTuning: tuning.id).map(\.manifest.title),
                        detector: detector,
                        editable: tuning.id != Tunings.standard.id,
                        onEdit: { loadForm(for: tuning) },
                        onDelete: { store.deleteTuning(id: tuning.id) }
                    )
                }
                .frame(height: 140)

                DisclosureGroup(
                    editingTuningId == nil ? "Ajouter un accordage" : "Modifier l’accordage",
                    isExpanded: $showAddForm
                ) {
                    VStack(alignment: .leading, spacing: 8) {
                        TextField("Nom (ex. Drop D)", text: $newName)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 60))], spacing: 8) {
                            ForEach(0..<6) { index in
                                TextField("Corde \(6 - index)", text: $newPitches[index])
                                    .textFieldStyle(.roundedBorder)
                            }
                        }
                        HStack {
                            Button(editingTuningId == nil ? "Ajouter" : "Enregistrer") { saveTuning() }
                                .disabled(newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            if editingTuningId != nil {
                                Button("Annuler") { resetForm() }
                            }
                        }
                        if !formError.isEmpty {
                            Text(formError).foregroundStyle(.red).font(.caption)
                        }
                    }
                    .padding(.top, 8)
                }
            }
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

    private func loadForm(for tuning: Tuning) {
        editingTuningId = tuning.id
        newName = tuning.name
        newPitches = tuning.stringPitches.map(NoteName.name)
        formError = ""
    }

    private func resetForm() {
        editingTuningId = nil
        newName = ""
        newPitches = Tunings.standard.stringPitches.map(NoteName.name)
        formError = ""
    }

    private func saveTuning() {
        formError = ""
        var pitches: [Int] = []
        for text in newPitches {
            guard let midi = NoteName.midi(from: text) else {
                formError = "Note invalide : \(text) (format attendu : E2, A#3...)"
                return
            }
            pitches.append(midi)
        }
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        if let editingTuningId {
            store.updateTuning(id: editingTuningId, name: name, pitches: pitches)
            selectedTuningId = editingTuningId
            resetForm()
            return
        }
        guard let tuning = store.addTuning(name: name, pitches: pitches) else { return }
        selectedTuningId = tuning.id
        newName = ""
    }
}

/// Jauge + note + fréquence : seule cette vue observe le détecteur en continu.
private struct TunerReadingView: View {
    @ObservedObject var detector: PitchDetector

    var body: some View {
        let reading = detector.reading
        let inTune = reading.map { abs($0.cents) < 10 } ?? false
        VStack(spacing: 24) {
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
        }
    }
}

/// Une ligne d'accordage ; n'observe le détecteur que pour la corde en cours.
private struct TuningRowView: View {
    let tuning: Tuning
    let selected: Bool
    let usedBy: [String]
    @ObservedObject var detector: PitchDetector
    let editable: Bool
    let onEdit: () -> Void
    let onDelete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(tuning.name)
                if selected {
                    Text("sélectionné")
                        .font(.caption2)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .background(.blue, in: Capsule())
                }
                Spacer()
                if editable {
                    Button(action: onEdit) {
                        Image(systemName: "pencil")
                    }
                    .buttonStyle(.plain)
                    .help("Modifier cet accordage")
                    Button(action: onDelete) {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.plain)
                    .help("Supprimer cet accordage")
                }
                HStack(spacing: 4) {
                    ForEach(Array(tuning.stringPitches.enumerated()), id: \.offset) { _, pitch in
                        let current = selected
                            && detector.reading?.midi.rounded() == Double(pitch)
                        Text(NoteName.name(from: pitch))
                            .font(.caption)
                            .foregroundStyle(current ? Color.accentColor : Color.secondary)
                    }
                }
            }
            if !usedBy.isEmpty {
                Text("utilisé par : " + usedBy.joined(separator: ", "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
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

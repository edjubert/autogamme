import AutogammeCore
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
    @StateObject private var notePlayer = NotePlayer()

    /// Accordage retenu par le picker, accordage classique en repli.
    private var selectedTuning: Tuning {
        store.tuning(id: selectedTuningId)
    }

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

                TuningNotesView(tuning: selectedTuning, detector: detector, player: notePlayer)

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
            detector.setTuning(selectedTuning)
            detector.start()
        }
        .onDisappear {
            detector.stop()
            notePlayer.stop()
        }
        // Tracked pitches snap to the strings of the displayed tuning.
        .onChange(of: selectedTuning) { _, tuning in
            detector.setTuning(tuning)
            notePlayer.stop()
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
        VStack(spacing: 24) {
            // « Écoute… » remplace la note tant qu'aucune hauteur stable n'est
            // suivie : silence, bruit, ou corde qui s'éteint.
            if let name = reading.noteName {
                Text(name)
                    .font(.system(size: 72, weight: .bold, design: .rounded))
                    .foregroundStyle(reading.inTune ? .green : .primary)
            } else {
                Text("Écoute…")
                    .font(.title2.weight(.medium))
                    .foregroundStyle(.secondary)
                    .frame(height: 86)
            }
            CentsGauge(cents: reading.listening ? nil : reading.cents)
                .frame(maxWidth: 320)
                .frame(height: 12)
            Text(reading.listening ? "-- Hz" : String(format: "%.1f Hz", reading.frequency))
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(reading.listening ? "-- cents" : String(format: "%+.0f cents", reading.cents))
                .font(.caption.monospacedDigit())
                .foregroundStyle(reading.inTune ? .green : .secondary)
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
                    ForEach(Array(tuning.stringPitches.enumerated()), id: \.offset) { index, pitch in
                        // La corde entendue vient du suivi, pas d'un arrondi local.
                        let current = selected && detector.reading.string == index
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

/// Reference notes for the selected tuning. Clicking a note plays its MIDI pitch.
private struct TuningNotesView: View {
    let tuning: Tuning
    @ObservedObject var detector: PitchDetector
    @ObservedObject var player: NotePlayer

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Notes de l’accordage")
                .font(.headline)
            HStack(spacing: 8) {
                ForEach(Array(tuning.stringPitches.enumerated()), id: \.offset) { index, pitch in
                    let name = NoteName.name(from: pitch)
                    let heard = detector.reading.string == index
                    let playing = player.playingMidi == pitch
                    Button {
                        player.play(midi: pitch)
                    } label: {
                        VStack(spacing: 2) {
                            Text(name)
                                .font(.system(.title3, design: .rounded).weight(.semibold))
                            Text("corde \(6 - index)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        .frame(minWidth: 64)
                        .padding(.vertical, 8)
                        .background(
                            RoundedRectangle(cornerRadius: 10)
                                .fill(playing ? Color.accentColor.opacity(0.22) : Color.secondary.opacity(0.10))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 10)
                                .strokeBorder(heard ? Color.accentColor : .clear, lineWidth: 2)
                        )
                    }
                    .buttonStyle(.plain)
                    .help("Jouer \(name)")
                }
            }
            Text("Clique une note pour entendre la hauteur MIDI.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

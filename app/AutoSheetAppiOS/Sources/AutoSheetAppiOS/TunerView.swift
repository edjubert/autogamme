import AutoSheetCore
import SwiftUI

/// Écran 4 : accordeur à partir du micro, avec l'accordage classique du package
/// et les accordages personnalisés de `TuningStore`.
@MainActor
struct TunerView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var store: TuningStore
    /// Volontairement non observé ici : seules les sous-vues de lecture suivent
    /// le détecteur, pour ne pas reconstruire la liste plusieurs fois par seconde.
    @State private var detector = PitchDetector()
    @State private var selectedTuningId = Tunings.standard.id
    @State private var form: TuningFormMode?

    private var selectedTuning: Tuning {
        store.tuning(id: selectedTuningId)
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TunerReadingView(detector: detector)
                        .frame(maxWidth: .infinity)
                }

                Section("Accordage") {
                    Picker("Accordage", selection: $selectedTuningId) {
                        ForEach(store.tunings) { tuning in
                            Text(tuning.name).tag(tuning.id)
                        }
                    }
                    TuningStringsView(tuning: selectedTuning, detector: detector)
                    if let error = store.errorMessage {
                        Text(error)
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }

                Section("Accordages") {
                    ForEach(store.tunings) { tuning in
                        TuningRowView(
                            tuning: tuning,
                            selected: tuning.id == selectedTuningId,
                            usedBy: store.titles(using: tuning, in: library.scores)
                        )
                        .contentShape(.rect)
                        .onTapGesture { selectedTuningId = tuning.id }
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            if tuning.id != Tunings.standard.id {
                                Button("Supprimer", systemImage: "trash", role: .destructive) {
                                    delete(tuning)
                                }
                                Button("Modifier", systemImage: "pencil") {
                                    form = .edit(tuning)
                                }
                            }
                        }
                        .contextMenu {
                            if tuning.id != Tunings.standard.id {
                                Button("Modifier", systemImage: "pencil") { form = .edit(tuning) }
                                Button("Supprimer", systemImage: "trash", role: .destructive) {
                                    delete(tuning)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Accordeur")
            .toolbar {
                Button("Ajouter un accordage", systemImage: "plus") {
                    form = .create
                }
            }
            .sheet(item: $form) { mode in
                TuningEditorView(mode: mode) { id in
                    selectedTuningId = id
                }
                .environmentObject(store)
            }
        }
        .onAppear {
            library.reload()
            detector.setTuning(selectedTuning)
            detector.start()
        }
        .onDisappear {
            detector.stop()
        }
        .onChange(of: selectedTuning) { _, tuning in
            detector.setTuning(tuning)
        }
        .onChange(of: store.tunings) { _, tunings in
            // Un accordage a pu disparaître pendant l'affichage du picker.
            if !tunings.contains(where: { $0.id == selectedTuningId }) {
                selectedTuningId = Tunings.standard.id
            }
        }
    }

    private func delete(_ tuning: Tuning) {
        store.delete(id: tuning.id)
        if selectedTuningId == tuning.id {
            selectedTuningId = Tunings.standard.id
        }
    }
}

/// Création ou modification d'un accordage.
private enum TuningFormMode: Identifiable {
    case create
    case edit(Tuning)

    var id: String {
        switch self {
        case .create: "create"
        case .edit(let tuning): tuning.id
        }
    }

    var title: String {
        switch self {
        case .create: "Nouvel accordage"
        case .edit: "Modifier l'accordage"
        }
    }
}

/// Jauge + note + fréquence : seule cette vue observe le détecteur en continu.
private struct TunerReadingView: View {
    @ObservedObject var detector: PitchDetector

    var body: some View {
        let reading = detector.reading
        VStack(spacing: 12) {
            // « Écoute… » remplace la note tant qu'aucune hauteur stable n'est
            // suivie : silence, bruit, ou corde qui s'éteint.
            if let name = reading.noteName {
                Text(name)
                    .font(.system(size: 76, weight: .bold, design: .rounded))
                    .foregroundStyle(reading.inTune ? .green : .primary)
            } else {
                Text("Écoute…")
                    .font(.title2.weight(.medium))
                    .foregroundStyle(.secondary)
                    .frame(height: 90)
            }
            CentsGauge(cents: reading.listening ? nil : reading.cents)
                .frame(height: 14)
                .padding(.horizontal, 24)
            Text(reading.listening ? "-- Hz" : String(format: "%.1f Hz", reading.frequency))
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
            Text(reading.listening ? "-- cents" : String(format: "%+.0f cents", reading.cents))
                .font(.caption.monospacedDigit())
                .foregroundStyle(reading.inTune ? .green : .secondary)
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
    }
}

/// Cordes de l'accordage retenu, la corde entendue ressort.
private struct TuningStringsView: View {
    let tuning: Tuning
    @ObservedObject var detector: PitchDetector

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                ForEach(Array(tuning.stringPitches.enumerated()), id: \.offset) { index, pitch in
                    // La corde entendue vient du suivi, pas d'un arrondi local.
                    let active = detector.reading.string == index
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
        .padding(.vertical, 4)
    }
}

/// Une ligne d'accordage : nom, cordes et morceaux qui l'utilisent.
private struct TuningRowView: View {
    let tuning: Tuning
    let selected: Bool
    let usedBy: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(tuning.name)
                if selected {
                    Image(systemName: "checkmark")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tint)
                }
                Spacer()
                Text(tuning.stringPitches.map(NoteName.name).joined(separator: " "))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            if !usedBy.isEmpty {
                Text("utilisé par : " + usedBy.joined(separator: ", "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .padding(.vertical, 2)
    }
}

private struct TuningEditorView: View {
    let mode: TuningFormMode
    let onSaved: (String) -> Void

    @EnvironmentObject private var store: TuningStore
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var pitches: [String]
    @State private var error = ""

    init(mode: TuningFormMode, onSaved: @escaping (String) -> Void) {
        self.mode = mode
        self.onSaved = onSaved
        switch mode {
        case .create:
            _name = State(initialValue: "")
            _pitches = State(initialValue: TuningPitches.texts(from: Tunings.standard.stringPitches))
        case .edit(let tuning):
            _name = State(initialValue: tuning.name)
            _pitches = State(initialValue: TuningPitches.texts(from: tuning.stringPitches))
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Nom") {
                    TextField("Ex. Drop D", text: $name)
                        .autocorrectionDisabled()
                }
                Section("Cordes, de la plus grave à la plus aiguë") {
                    ForEach(0..<TuningPitches.stringCount, id: \.self) { index in
                        HStack {
                            Text("Corde \(TuningPitches.stringCount - index)")
                                .foregroundStyle(.secondary)
                            TextField("Ex. E2", text: $pitches[index])
                                .multilineTextAlignment(.trailing)
                                .monospaced()
                                .autocorrectionDisabled()
                                .textInputAutocapitalization(.characters)
                        }
                    }
                }
                if !error.isEmpty {
                    Section {
                        Text(error)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle(mode.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annuler") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Enregistrer") { save() }
                }
            }
        }
    }

    private func save() {
        guard let values = TuningPitches.parse(pitches) else {
            error = TuningPitches.validationError(pitches) ?? "Notes invalides."
            return
        }
        error = ""
        let saved: Tuning?
        switch mode {
        case .create:
            saved = store.add(name: name, pitches: values)
        case .edit(let tuning):
            saved = store.update(id: tuning.id, name: name, pitches: values) ? tuning : nil
        }
        guard let saved else {
            error = store.errorMessage ?? "Impossible d'enregistrer l'accordage."
            return
        }
        onSaved(saved.id)
        dismiss()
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

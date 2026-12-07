import SwiftUI

/// Édition manuelle de la tablature : on modifie tablature.json puis le moteur
/// régénère la tablature ASCII, le PDF et le MIDI de lecture.
struct TabEditorView: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    let generation: Generation

    @State private var document: TabDocument?
    @State private var notes: [TabDocumentNote] = []
    @State private var windowStart = 0
    @State private var addString = 0
    @State private var addFret = 0
    @State private var addCell = 0
    @State private var errorMessage = ""

    private let windowSize = 16

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Éditer la tablature").font(.headline)
            if let document {
                windowControls(document)
                Divider()
                noteList
                Divider()
                addForm(document)
                Divider()
                footer
            } else {
                Text("Pas de tablature.json pour cette génération. Utilise « Regénérer » pour la créer.")
                    .foregroundStyle(.secondary)
                HStack {
                    Spacer()
                    Button("Fermer") { dismiss() }
                }
            }
        }
        .padding(20)
        .frame(width: 660, height: 580)
        .onAppear(perform: load)
    }

    private var maxCell: Int {
        notes.map(\.cell).max() ?? 0
    }

    private func windowControls(_ document: TabDocument) -> some View {
        HStack(spacing: 12) {
            Stepper(
                value: $windowStart,
                in: 0...max(0, maxCell),
                step: windowSize
            ) {
                Text("cases \(windowStart)–\(min(windowStart + windowSize, maxCell + 1))")
                    .monospacedDigit()
            }
            Spacer()
            Text("\(notes.count) notes · mesure \(document.beatsPerBar ?? 4)/4")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var noteList: some View {
        List {
            ForEach($notes) { $note in
                if note.cell >= windowStart, note.cell < windowStart + windowSize {
                    HStack(spacing: 10) {
                        Text("case \(note.cell)")
                            .font(.caption.monospacedDigit())
                            .frame(width: 70, alignment: .leading)
                        Text(stringLabel(note.string))
                            .frame(width: 40, alignment: .leading)
                        TextField("frette", value: $note.fret, format: .number)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 64)
                        Toggle("◇", isOn: Binding(
                            get: { note.harmonic ?? false },
                            set: { note.harmonic = $0 }
                        ))
                        .toggleStyle(.checkbox)
                        .help("Harmonique")
                        Spacer()
                        Button {
                            delete(id: note.id)
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Supprimer la note")
                    }
                }
            }
        }
        .frame(minHeight: 220)
    }

    private func addForm(_ document: TabDocument) -> some View {
        HStack(spacing: 10) {
            Text("Ajouter").font(.caption).foregroundStyle(.secondary)
            TextField("case", value: $addCell, format: .number)
                .textFieldStyle(.roundedBorder)
                .frame(width: 60)
            Picker("corde", selection: $addString) {
                ForEach(Array(document.tuning.enumerated()), id: \.offset) { index, pitch in
                    Text(stringLabel(index) + " (" + NoteName.name(from: pitch) + ")").tag(index)
                }
            }
            .frame(width: 130)
            TextField("frette", value: $addFret, format: .number)
                .textFieldStyle(.roundedBorder)
                .frame(width: 64)
            Button("Ajouter") { addNote() }
        }
    }

    private var footer: some View {
        HStack {
            if !errorMessage.isEmpty {
                Text(errorMessage).font(.caption).foregroundStyle(.red)
            }
            Spacer()
            Button("Annuler") { dismiss() }
            Button("Enregistrer") { save() }
                .keyboardShortcut(.defaultAction)
                .disabled(store.isRerendering)
            if store.isRerendering {
                ProgressView().controlSize(.small)
            }
        }
    }

    private func stringLabel(_ index: Int) -> String {
        guard let document, index < document.tuning.count else { return "?" }
        return NoteName.name(from: document.tuning[index])
    }

    private func load() {
        document = store.tabDocument(for: generation)
        notes = document?.notes ?? []
        windowStart = 0
        addCell = notes.map(\.cell).min() ?? 0
        errorMessage = ""
    }

    private func delete(id: String) {
        notes.removeAll { $0.id == id }
    }

    private func addNote() {
        guard let document else { return }
        guard (0...24).contains(addFret) else {
            errorMessage = "Frette invalide (0 à 24)."
            return
        }
        guard (0..<document.tuning.count).contains(addString) else { return }
        guard addCell >= 0 else { return }
        notes.removeAll { $0.cell == addCell && $0.string == addString }
        notes.append(TabDocumentNote(cell: addCell, string: addString, fret: addFret, harmonic: false))
        notes.sort { ($0.cell, $0.string) < ($1.cell, $1.string) }
        errorMessage = ""
    }

    private func save() {
        guard var updated = document else { return }
        for note in notes where !(0...24).contains(note.fret) || note.cell < 0 {
            errorMessage = "Frette ou case invalide."
            return
        }
        updated.notes = notes.sorted { ($0.cell, $0.string) < ($1.cell, $1.string) }
        Task {
            await store.saveTabDocument(updated, for: generation.id)
            if let error = store.tuningError, !error.isEmpty {
                errorMessage = error
            } else {
                dismiss()
            }
        }
    }
}

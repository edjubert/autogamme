import AutogammeCore
import SwiftUI

/// Édition directe de la tablature : rendu Canvas natif, sélection au clic,
/// saisie au clavier, glisser-déposer et menu contextuel. L'enregistrement
/// passe par `store.saveTabDocument`, qui réécrit tablature.json puis fait
/// régénérer la tablature ASCII, le PDF et le MIDI par le moteur.
struct TabEditorView: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    let generation: Generation

    @State private var editor: TabDocumentEditor?
    @State private var cursor: TabCursor?
    @State private var drag: TabDragState?
    @State private var digits = ""
    @State private var digitToken = 0
    @State private var zoom: CGFloat = 1
    @State private var errorMessage = ""
    @State private var confirmingDiscard = false
    @FocusState private var boardFocused: Bool

    private let zoomStep: CGFloat = 0.2
    private let zoomRange: ClosedRange<CGFloat> = 0.6...2.4

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if let editor {
                board(editor)
            } else {
                emptyState
            }
            Divider()
            footer
        }
        .frame(minWidth: 900, idealWidth: 1060, minHeight: 540, idealHeight: 720)
        .onAppear(perform: load)
        .confirmationDialog(
            "Fermer sans enregistrer ?",
            isPresented: $confirmingDiscard,
            titleVisibility: .visible
        ) {
            Button("Fermer sans enregistrer", role: .destructive) { dismiss() }
            Button("Continuer l'édition", role: .cancel) {}
        } message: {
            Text("Les modifications apportées à la tablature seront perdues.")
        }
    }

    // MARK: - Grille

    private var beatsPerBar: Int { max(editor?.document.beatsPerBar ?? 4, 1) }

    private var cellsPerBar: Int { beatsPerBar * TabGrid.cellsPerBeat }

    /// Un système couvre deux mesures.
    private var cellsPerSystem: Int { cellsPerBar * 2 }

    private var lastUsedCell: Int { editor?.document.notes.map(\.cell).max() ?? 0 }

    private var systemStarts: [Int] {
        let needed = min(lastUsedCell + 1, TabDocumentEditor.maxCell + 1)
        let systems = max(1, Int((Double(needed) / Double(cellsPerSystem)).rounded(.up)))
        return Array(stride(from: 0, to: systems * cellsPerSystem, by: cellsPerSystem))
    }

    private func layout(for firstCell: Int, strings: Int) -> TabSystemLayout {
        TabSystemLayout(
            firstCell: firstCell,
            cellCount: cellsPerSystem,
            cellsPerBar: cellsPerBar,
            stringCount: strings,
            scale: zoom
        )
    }

    private func board(_ editor: TabDocumentEditor) -> some View {
        let strings = max(editor.stringCount, 1)
        return ScrollViewReader { proxy in
            ScrollView([.horizontal, .vertical]) {
                LazyVStack(alignment: .leading, spacing: 18 * zoom) {
                    ForEach(systemStarts, id: \.self) { firstCell in
                        TabSystemView(
                            layout: layout(for: firstCell, strings: strings),
                            tuning: editor.document.tuning,
                            notes: editor.document.notes.filter {
                                $0.cell >= firstCell && $0.cell < firstCell + cellsPerSystem
                            },
                            cursor: cursor,
                            drag: drag,
                            onSelect: select,
                            onDragChanged: dragChanged,
                            onDragEnded: dragEnded,
                            onDelete: delete,
                            onToggleHarmonic: toggleHarmonic,
                            onAddNote: addNote(cell:string:)
                        )
                        .id(firstCell)
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(TabSystemLayout.paper)
            .onChange(of: cursor?.cell) { _, cell in
                guard let cell else { return }
                withAnimation(.easeOut(duration: 0.15)) {
                    proxy.scrollTo((cell / cellsPerSystem) * cellsPerSystem, anchor: .center)
                }
            }
        }
        .focusable()
        .focused($boardFocused)
        .onKeyPress(phases: .down) { press in handleKey(press) }
        .onAppear {
            if cursor == nil {
                cursor = TabCursor(cell: 0, string: 0)
            }
            boardFocused = true
        }
    }

    // MARK: - En-tête et pied

    private var header: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Éditer la tablature").font(.headline)
                Text(generation.manifest.title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            Button { undo() } label: {
                Image(systemName: "arrow.uturn.backward")
            }
            .disabled(!(editor?.canUndo ?? false))
            .help("Annuler la dernière modification (⌘Z)")
            Button { redo() } label: {
                Image(systemName: "arrow.uturn.forward")
            }
            .disabled(!(editor?.canRedo ?? false))
            .help("Rétablir la modification annulée (⇧⌘Z)")
            Divider().frame(height: 16)
            zoomControls
            if let editor {
                Text("\(editor.document.notes.count) notes · \(beatsPerBar)/4")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
    }

    private var zoomControls: some View {
        HStack(spacing: 4) {
            Button { setZoom(zoom - zoomStep) } label: {
                Image(systemName: "minus.magnifyingglass")
            }
            .disabled(zoom <= zoomRange.lowerBound)
            .help("Réduire la largeur des cases (⌘−)")
            Text(String(format: "%.1f×", zoom))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 34)
            Button { setZoom(zoom + zoomStep) } label: {
                Image(systemName: "plus.magnifyingglass")
            }
            .disabled(zoom >= zoomRange.upperBound)
            .help("Agrandir la largeur des cases (⌘+)")
        }
    }

    private var footer: some View {
        HStack(spacing: 12) {
            if !errorMessage.isEmpty {
                Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.red)
                    .lineLimit(2)
            }
            if store.isRerendering {
                ProgressView().controlSize(.small)
                Text("Recalcul de la tablature…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if editor?.hasUnsavedChanges == true {
                Label("Modifications non enregistrées", systemImage: "pencil.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            Button("Annuler") { cancel() }
                .help("Fermer la feuille sans enregistrer")
            Button("Enregistrer") { save() }
                .keyboardShortcut(.defaultAction)
                .disabled(store.isRerendering || editor == nil)
                .help("Écrire tablature.json et régénérer la tablature")
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Text("Pas de tablature.json pour cette génération.")
                .foregroundStyle(.secondary)
            Text("Utilise « Regénérer » depuis la fiche du morceau pour la créer.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Button("Fermer") { dismiss() }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Chargement et enregistrement

    private func load() {
        guard let document = store.tabDocument(for: generation) else {
            editor = nil
            return
        }
        let loaded = TabDocumentEditor(document: document)
        editor = loaded
        cursor = loaded.document.notes.first.map { TabCursor(cell: $0.cell, string: $0.string) }
            ?? TabCursor(cell: 0, string: 0)
        digits = ""
        errorMessage = ""
    }

    private func save() {
        guard var editing = editor else { return }
        Task {
            await store.saveTabDocument(editing.document, for: generation.id)
            if let error = store.tuningError, !error.isEmpty {
                errorMessage = error
            } else {
                editing.markSaved()
                editor = editing
                errorMessage = ""
            }
        }
    }

    private func cancel() {
        if editor?.hasUnsavedChanges == true {
            confirmingDiscard = true
        } else {
            dismiss()
        }
    }

    // MARK: - Édition

    private func select(_ target: TabCursor) {
        cursor = target
        digits = ""
        boardFocused = true
    }

    private func moveCursor(cells: Int, strings: Int) {
        guard let current = cursor, let editor else { return }
        let lastCell = min(systemStarts.count * cellsPerSystem - 1, TabDocumentEditor.maxCell)
        let lastString = max(editor.stringCount, 1) - 1
        cursor = TabCursor(
            cell: min(max(current.cell + cells, 0), lastCell),
            string: min(max(current.string + strings, 0), lastString)
        )
        digits = ""
    }

    /// Saisie directe de la frette : le premier chiffre s'affiche tout de suite,
    /// le second complète la valeur (0 à 24). Deux chiffres sur la même case ne
    /// forment qu'une étape d'annulation.
    private func entry(_ digit: Character) {
        guard let cursor, var editing = editor else { return }
        var buffer = digits + String(digit)
        if let value = Int(buffer), value > TabDocumentEditor.maxFret {
            buffer = String(digit)
        }
        guard let fret = Int(buffer) else {
            digits = ""
            return
        }
        editing.setFret(cell: cursor.cell, string: cursor.string, fret: fret, coalesce: true)
        editor = editing
        digits = buffer.count >= 2 ? "" : buffer
        digitToken += 1
        let token = digitToken
        Task {
            try? await Task.sleep(for: .seconds(1.2))
            if token == digitToken {
                digits = ""
            }
        }
    }

    private func deleteSelected() {
        guard let cursor else { return }
        delete(TabDocumentNote(cell: cursor.cell, string: cursor.string, fret: 0))
        digits = ""
    }

    private func delete(_ note: TabDocumentNote) {
        guard var editing = editor else { return }
        if editing.removeNote(cell: note.cell, string: note.string) {
            editor = editing
        }
    }

    private func toggleHarmonic(_ note: TabDocumentNote) {
        guard var editing = editor else { return }
        if editing.toggleHarmonic(cell: note.cell, string: note.string) {
            editor = editing
        }
    }

    private func addNote(cell: Int, string: Int) {
        guard var editing = editor else { return }
        if editing.setFret(cell: cell, string: string, fret: 0) {
            editor = editing
            select(TabCursor(cell: cell, string: string))
        }
    }

    private func dragChanged(_ note: TabDocumentNote, to target: TabCursor) {
        if drag?.note != note {
            boardFocused = true
        }
        drag = TabDragState(note: note, target: target)
    }

    private func dragEnded(_ note: TabDocumentNote, to target: TabCursor) {
        defer { drag = nil }
        guard var editing = editor else { return }
        if editing.moveNote(
            fromCell: note.cell,
            fromString: note.string,
            toCell: target.cell,
            toString: target.string
        ) {
            editor = editing
            select(target)
        }
    }

    private func undo() {
        guard var editing = editor, editing.canUndo else { return }
        editing.undo()
        editor = editing
        digits = ""
    }

    private func redo() {
        guard var editing = editor, editing.canRedo else { return }
        editing.redo()
        editor = editing
        digits = ""
    }

    private func setZoom(_ value: CGFloat) {
        zoom = min(max(value, zoomRange.lowerBound), zoomRange.upperBound)
    }

    private func handleKey(_ press: KeyPress) -> KeyPress.Result {
        if press.modifiers.contains(.command) {
            switch press.characters.lowercased() {
            case "z":
                press.modifiers.contains(.shift) ? redo() : undo()
                return .handled
            case "=", "+":
                setZoom(zoom + zoomStep)
                return .handled
            case "-", "_":
                setZoom(zoom - zoomStep)
                return .handled
            default:
                return .ignored
            }
        }
        if press.characters.count == 1, let digit = press.characters.first, digit.isNumber {
            entry(digit)
            return .handled
        }
        switch press.key {
        case .leftArrow:
            moveCursor(cells: -1, strings: 0)
            return .handled
        case .rightArrow:
            moveCursor(cells: 1, strings: 0)
            return .handled
        case .upArrow:
            moveCursor(cells: 0, strings: 1)
            return .handled
        case .downArrow:
            moveCursor(cells: 0, strings: -1)
            return .handled
        case .delete, .deleteForward:
            deleteSelected()
            return .handled
        default:
            return .ignored
        }
    }
}

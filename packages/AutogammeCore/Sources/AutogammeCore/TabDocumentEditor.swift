import Foundation

/// Edits a tablature document with undo and redo, validating cells, strings,
/// and frets on every mutation.
public struct TabDocumentEditor {
    public static let maxFret = 24
    public static let maxCell = 4096
    public static let undoDepth = 100

    public private(set) var document: TabDocument

    private var baseline: TabDocument
    private var undoStack: [TabDocument] = []
    private var redoStack: [TabDocument] = []
    private var coalesceKey: String?

    public init(document: TabDocument) {
        var sorted = document
        sorted.notes.sort(by: Self.order)
        self.document = sorted
        baseline = sorted
    }

    public var stringCount: Int { document.tuning.count }

    public var canUndo: Bool { !undoStack.isEmpty }

    public var canRedo: Bool { !redoStack.isEmpty }

    public var hasUnsavedChanges: Bool { document != baseline }

    public func note(cell: Int, string: Int) -> TabDocumentNote? {
        document.notes.first { $0.cell == cell && $0.string == string }
    }

    public func notes(inCell cell: Int) -> [TabDocumentNote] {
        document.notes.filter { $0.cell == cell }
    }

    @discardableResult
    public mutating func setFret(cell: Int, string: Int, fret: Int, coalesce: Bool = false) -> Bool {
        guard isValid(cell: cell), isValid(string: string), (0...Self.maxFret).contains(fret) else {
            return false
        }
        guard let index = document.notes.firstIndex(where: { $0.cell == cell && $0.string == string }) else {
            commit(coalescingWith: coalesce ? Self.key(cell: cell, string: string) : nil)
            document.notes.append(TabDocumentNote(cell: cell, string: string, fret: fret))
            document.notes.sort(by: Self.order)
            return true
        }
        guard document.notes[index].fret != fret else { return true }
        commit(coalescingWith: coalesce ? Self.key(cell: cell, string: string) : nil)
        document.notes[index].fret = fret
        return true
    }

    @discardableResult
    public mutating func removeNote(cell: Int, string: Int) -> Bool {
        guard let index = document.notes.firstIndex(where: { $0.cell == cell && $0.string == string }) else {
            return false
        }
        commit(coalescingWith: nil)
        document.notes.remove(at: index)
        return true
    }

    @discardableResult
    public mutating func moveNote(fromCell: Int, fromString: Int, toCell: Int, toString: Int) -> Bool {
        guard isValid(cell: toCell), isValid(string: toString) else { return false }
        guard fromCell != toCell || fromString != toString else { return false }
        guard let index = document.notes.firstIndex(where: { $0.cell == fromCell && $0.string == fromString }) else {
            return false
        }
        let moved = document.notes[index]
        var notes = document.notes
        notes.remove(at: index)
        notes.removeAll { $0.cell == toCell && $0.string == toString }
        commit(coalescingWith: nil)
        notes.append(
            TabDocumentNote(cell: toCell, string: toString, fret: moved.fret, harmonic: moved.harmonic)
        )
        document.notes = notes.sorted(by: Self.order)
        return true
    }

    @discardableResult
    public mutating func toggleHarmonic(cell: Int, string: Int) -> Bool {
        guard let index = document.notes.firstIndex(where: { $0.cell == cell && $0.string == string }) else {
            return false
        }
        commit(coalescingWith: nil)
        document.notes[index].harmonic = !(document.notes[index].harmonic ?? false)
        return true
    }

    @discardableResult
    public mutating func undo() -> Bool {
        guard let previous = undoStack.popLast() else { return false }
        redoStack.append(document)
        document = previous
        coalesceKey = nil
        return true
    }

    @discardableResult
    public mutating func redo() -> Bool {
        guard let next = redoStack.popLast() else { return false }
        undoStack.append(document)
        document = next
        coalesceKey = nil
        return true
    }

    public mutating func markSaved() {
        baseline = document
    }

    private mutating func commit(coalescingWith key: String?) {
        if let key, key == coalesceKey { return }
        coalesceKey = key
        undoStack.append(document)
        if undoStack.count > Self.undoDepth {
            undoStack.removeFirst(undoStack.count - Self.undoDepth)
        }
        redoStack.removeAll()
    }

    private func isValid(cell: Int) -> Bool {
        (0...Self.maxCell).contains(cell)
    }

    private func isValid(string: Int) -> Bool {
        (0..<max(stringCount, 1)).contains(string)
    }

    private static func key(cell: Int, string: Int) -> String {
        "\(cell)-\(string)"
    }

    private static func order(_ lhs: TabDocumentNote, _ rhs: TabDocumentNote) -> Bool {
        (lhs.cell, lhs.string) < (rhs.cell, rhs.string)
    }
}

import AppKit

// Keep a separate identity for each occurrence of a clip. A value can fill several fields.
struct PasteStack {
    struct Entry: Identifiable {
        let id = UUID()
        let clipID: UUID
    }

    enum State { case closed, collecting, paused }

    private(set) var state: State = .closed
    private(set) var entries: [Entry] = []
    private var beforeEdit: [Entry]?

    var ids: [UUID] { entries.map(\.clipID) }
    var canUndo: Bool { beforeEdit != nil }

    mutating func start() { state = .collecting }

    mutating func pause() {
        if state == .collecting { state = .paused }
    }

    mutating func end() { self = PasteStack() }

    mutating func add(_ ids: [UUID]) {
        guard !ids.isEmpty else { return }
        if state == .closed { start() }
        let new = ids.map { Entry(clipID: $0) }
        entries += new
        // Undoing a manual edit must keep subsequent copies.
        beforeEdit?.append(contentsOf: new)
    }

    mutating func move(_ id: UUID, by offset: Int) {
        guard let index = entries.firstIndex(where: { $0.id == id }),
              entries.indices.contains(index + offset) else { return }
        beforeEdit = entries
        entries.swapAt(index, index + offset)
    }

    mutating func reverse() {
        guard entries.count > 1 else { return }
        beforeEdit = entries
        entries.reverse()
    }

    mutating func remove(_ id: UUID) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        beforeEdit = entries
        entries.remove(at: index)
    }

    mutating func undo() {
        guard let beforeEdit else { return }
        entries = beforeEdit
        self.beforeEdit = nil
    }

    mutating func forget(_ clipIDs: Set<UUID>) {
        entries.removeAll { clipIDs.contains($0.clipID) }
        beforeEdit?.removeAll { clipIDs.contains($0.clipID) }
        if beforeEdit?.map(\.id) == entries.map(\.id) { beforeEdit = nil }
    }

    mutating func consume(_ entryIDs: Set<UUID>) {
        entries.removeAll { entryIDs.contains($0.id) }
        beforeEdit = nil
        if entries.isEmpty { end() }
    }
}

extension History {
    func addDropToStack(_ board: NSPasteboard, source: Source) -> Bool {
        guard stack.state == .collecting, !paused else { return false }
        let version = board.changeCount
        do {
            guard let capture = try Capture.read(board, source: source, excluded: Set(excluded)),
                  version == board.changeCount, stack.state == .collecting, !paused,
                  let id = add(capture) else { return false }
            stack.add([id])
            return true
        } catch {
            notice = error.localizedDescription
            stackError = notice
            return false
        }
    }

    // A copy is complete after the clipboard write. A direct paste also needs a delivery target.
    func takeFromStack(_ entryID: UUID?, paste: (() -> Bool)? = nil) -> Bool {
        guard stack.state == .collecting else { return false }
        let entries = stack.entries.filter { entryID == nil || $0.id == entryID }
        guard !entries.isEmpty else { return false }
        let ids = entries.map(\.clipID)
        guard let version = putOnClipboard(ids, plain: plainByDefault) else {
            stackError = notice
            return false
        }
        guard board.changeCount == version else {
            stackError = "The clipboard changed. Try again."
            return false
        }
        if let paste {
            guard paste() else {
                stack.pause()
                return false
            }
            markPasted(ids)
        }
        stack.consume(Set(entries.map(\.id)))
        return true
    }
}

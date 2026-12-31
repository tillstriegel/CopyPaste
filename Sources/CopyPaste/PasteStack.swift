import AppKit

// A stack can hold several occurrences or separate fields of the same original.
// Only the original participates in history and paste order.
struct PasteItem: Identifiable {
    let id: UUID
    let clipID: UUID
    var fragment: String?

    static func clip(_ id: UUID) -> PasteItem { PasteItem(id: id, clipID: id) }
}

struct PasteStack {
    enum Split {
        case lines, cells, commas, semicolons

        private var isCSV: Bool { self == .commas || self == .semicolons }

        private func isPadding(_ scalar: Unicode.Scalar) -> Bool {
            isCSV && (scalar == " " || scalar == "\t")
        }

        func values(in text: String) throws -> [String] {
            var input = text[...].unicodeScalars
            if isCSV && input.first == "\u{FEFF}" { input.removeFirst() }
            var values: [String] = []
            while !input.isEmpty {
                input = input.drop { separates($0) || isPadding($0) }
                guard !input.isEmpty else { break }
                let field: String
                if self != .lines, let quoted = quotedCell(&input) {
                    field = quoted
                } else {
                    let end = input.firstIndex(where: separates) ?? input.endIndex
                    let raw = input[..<end]
                    if isCSV && raw.contains("\"") {
                        throw AppError("Check the double quotes and the selected separator.")
                    }
                    field = isCSV ? String(raw).trimmingCharacters(in: CharacterSet(charactersIn: " \t")) : String(raw)
                    input = input[end...]
                }
                if field.unicodeScalars.allSatisfy({ $0 == " " || $0.properties.isWhitespace }) { continue }
                guard values.count < 1_000 else { throw AppError("Split up to 1,000 values at a time.") }
                values.append(field)
            }
            guard values.count > 1 else { throw AppError("Choose at least two nonempty lines or cells.") }
            return values
        }

        private func separates(_ scalar: Unicode.Scalar) -> Bool {
            switch scalar {
            case "\t": return self == .cells
            case ",": return self == .commas
            case ";": return self == .semicolons
            case "\n", "\r", "\u{0B}", "\u{0C}", "\u{85}", "\u{2028}", "\u{2029}": return true
            default: return false
            }
        }

        // A pair of double quotes inside a quoted cell represents one double quote.
        // If a spreadsheet cell is incomplete, keep its text. CSV requires valid quotes.
        private func quotedCell(_ input: inout Substring.UnicodeScalarView) -> String? {
            guard input.first == "\"" else { return nil }
            let start = input.index(after: input.startIndex)
            guard var index = input[start...].firstIndex(of: "\"") else { return nil }
            // Most quoted cells need no unescaping. Copy their contents in one pass.
            var value = String(input[start..<index]).unicodeScalars
            while index < input.endIndex {
                let scalar = input[index]
                input.formIndex(after: &index)
                if scalar == "\"" {
                    if index != input.endIndex && input[index] == "\"" {
                        input.formIndex(after: &index)
                    } else {
                        while index != input.endIndex && isPadding(input[index]) { input.formIndex(after: &index) }
                        guard index == input.endIndex || separates(input[index]) else { return nil }
                        input = input[index...]
                        return String(value)
                    }
                }
                value.append(scalar)
            }
            return nil
        }
    }

    enum State { case closed, collecting, paused }

    private(set) var state: State = .closed
    private(set) var entries: [PasteItem] = []
    private var beforeEdit: [PasteItem]?
    // A skipped copy belongs to the destination. Do not retain its contents.
    var prefersClipboard = false

    var ids: [UUID] { entries.map(\.clipID) }
    var canUndo: Bool { beforeEdit != nil }

    mutating func start() {
        state = .collecting
        prefersClipboard = false
    }

    mutating func pause() {
        if state == .collecting { state = .paused }
    }

    mutating func end() { self = PasteStack() }

    mutating func add(_ ids: [UUID], undoable: Bool = false) {
        guard !ids.isEmpty else { return }
        if state == .closed { start() }
        prefersClipboard = false
        let new = ids.map { PasteItem(id: UUID(), clipID: $0) }
        // A shelf selection is a single edit. Subsequent copies survive Undo.
        if undoable { beforeEdit = entries }
        else { beforeEdit?.append(contentsOf: new) }
        entries += new
    }

    mutating func split(_ clip: Clip, by mode: Split, replacing entryID: UUID? = nil) throws {
        guard clip.canPasteText else { throw AppError("Choose a text item to split.") }
        let fields = try mode.values(in: clip.text)
        let new = fields.map { PasteItem(id: UUID(), clipID: clip.id, fragment: $0) }
        if let entryID {
            guard let index = entries.firstIndex(where: { $0.id == entryID && $0.clipID == clip.id && $0.fragment == nil })
            else { throw AppError("This stack item is no longer available.") }
            beforeEdit = entries
            entries.replaceSubrange(index...index, with: new)
        } else {
            if state == .closed { start() }
            prefersClipboard = false
            beforeEdit = entries
            entries += new
        }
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

    mutating func forget(_ clipIDs: Set<UUID>, edited: Set<UUID> = []) {
        func stale(_ item: PasteItem) -> Bool {
            clipIDs.contains(item.clipID) || (item.fragment != nil && edited.contains(item.clipID))
        }
        entries.removeAll(where: stale)
        beforeEdit?.removeAll(where: stale)
        if beforeEdit?.map(\.id) == entries.map(\.id) { beforeEdit = nil }
    }

    mutating func consume(_ entryIDs: Set<UUID>) {
        entries.removeAll { entryIDs.contains($0.id) }
        beforeEdit = nil
        if entries.isEmpty { end() }
    }
}

extension History {
    var useClipboardForPasteKey: Bool {
        stack.prefersClipboard && bindings.active(.next) == .pasteNext
    }

    func splitIntoStack(_ id: UUID, by mode: PasteStack.Split, replacing entryID: UUID? = nil) -> Bool {
        if entryID == nil && !prepareStackAddition([id]) { return false }
        do {
            let clip = try capture(id).clip
            try stack.split(clip, by: mode, replacing: entryID)
            return true
        } catch {
            notice = error.localizedDescription
            if entryID != nil { stackError = notice }
            return false
        }
    }

    func addDropToStack(_ board: NSPasteboard, source: Source) -> Bool {
        guard stack.state == .collecting else { return false }
        let version = board.changeCount
        do {
            guard let capture = try readCopy(board, source: source),
                  version == board.changeCount, stack.state == .collecting else { return false }
            return saveCopy(capture)
        } catch {
            notice = error.localizedDescription
            stackError = notice
            return false
        }
    }

    // A copy is complete after the clipboard write. A direct paste also needs a delivery target.
    func takeFromStack(_ entryID: UUID?, viaPasteKey: Bool = false, destination: Source = .local,
                       paste: (() -> Bool)? = nil) -> Bool {
        guard stack.state == .collecting else { return false }
        let queued = stack.entries
        let entries = entryID.map { id in queued.filter { $0.id == id } } ?? queued
        guard !entries.isEmpty else { return false }
        // Save the last copy before replacing the clipboard. Paste All uses
        // the entries the user saw and leaves a new arrival in the queue.
        let sources = library.clips
        let previous = board.changeCount
        poll()
        guard stack.state == .collecting else { return false }
        guard board.changeCount == previous else {
            stackError = Capture.clipboardChanged.message
            return false
        }
        // The key press can beat the next poll and shortcut removal. Forward
        // just that press without writing anything or advancing the queue.
        if viaPasteKey && stack.prefersClipboard { return paste?() ?? false }
        // A clipboard provider can run the event loop. Appending a new copy is fine,
        // but do not deliver an entry that changed while the provider was working.
        guard stack.entries.starts(with: queued, by: { $0.id == $1.id }),
              entries.allSatisfy({ sources[$0.clipID]?.fingerprint == library.clips[$0.clipID]?.fingerprint }) else {
            stackError = "The stack changed. Check the order and try again."
            return false
        }
        guard let version = putOnClipboard(entries, plain: usesPlainText(in: destination)) else {
            stackError = notice
            return false
        }
        guard board.changeCount == version else {
            stackError = Capture.clipboardChanged.message
            return false
        }
        if let paste, !paste() {
            stack.pause()
            return false
        }
        stack.consume(Set(entries.map(\.id)))
        if paste != nil { markPasted(entries.map(\.clipID)) }
        return true
    }
}

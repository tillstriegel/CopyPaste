import Combine
import Foundation

// A draft is a snapshot for one paste. Only the source IDs are used for recency.
@MainActor
final class PasteDraft: ObservableObject {
    struct Part: Identifiable {
        let id = UUID()
        let clipID: UUID
        let kind: Kind
        let text: String
    }

    enum Separator: String, CaseIterable {
        case line = "New line", paragraph = "Blank line", space = "Space", comma = "Comma"
        case tab = "Tab", none = "Nothing", custom = "Custom"

        func value(custom: String) -> String {
            switch self {
            case .line: return "\n"
            case .paragraph: return "\n\n"
            case .space: return " "
            case .comma: return ", "
            case .tab: return "\t"
            case .none: return ""
            case .custom: return custom
            }
        }
    }

    @Published private(set) var parts: [Part]
    private let originalOrder: [UUID]
    @Published private(set) var separator: Separator = .line
    @Published private(set) var customSeparator = ""
    @Published private(set) var editError: String?
    @Published private(set) var transformation: Task<Void, Never>?
    @Published var text: String {
        didSet {
            revision &+= 1
            // Two spellings can look identical but put different bytes on the clipboard.
            hasEdits = !(text as NSString).isEqual(to: joined)
            transformation?.cancel()
            if editError != nil { editError = nil }
        }
    }
    private(set) var finder = DraftFinder()
    var selectionToRestore: NSRange?
    private(set) var joined: String
    // Copies made while the editor is open belong to the next paste.
    var stackEntries: Set<UUID> = []

    var ids: [UUID] { parts.map(\.clipID) }
    private(set) var hasEdits = false
    private(set) var revision = 0
    var ready: Bool { !text.isEmpty && transformation == nil && !finder.replacing }

    init(parts: [Part]) throws {
        self.parts = parts
        originalOrder = parts.map(\.id)
        let initial = try Capture.joinedText(parts.map(\.text))
        joined = initial
        text = initial
    }

    func prepareToResume() -> Bool {
        guard separator != .line || parts.map(\.id) != originalOrder || hasEdits else { return false }
        transformation?.cancel()
        selectionToRestore = finder.editor?.selectedRange()
        // An old Find operation must not change the resumed text.
        finder.editor = nil
        finder = DraftFinder()
        return true
    }

    func join(with separator: Separator, custom: String? = nil) {
        guard !hasEdits else { return }
        let gap = separator.value(custom: custom ?? customSeparator)
        do { joined = try Capture.joinedText(parts.map(\.text), separator: gap) }
        catch {
            editError = "Over 64 MiB. Use a shorter separator."
            return
        }
        self.separator = separator
        if let custom { customSeparator = custom }
        text = joined
    }

    func move(_ id: UUID, by offset: Int) {
        guard !hasEdits, let index = parts.firstIndex(where: { $0.id == id }),
              parts.indices.contains(index + offset) else { return }
        parts.swapAt(index, index + offset)
        join(with: separator)
    }

    func reverse() {
        guard !hasEdits else { return }
        parts.reverse()
        join(with: separator)
    }

    func resetEdits() { text = joined }

    func transform(_ operation: TextTransform) {
        transform { text in await operation.apply(to: text) }
    }

    func transform(_ change: @escaping @MainActor (String) async throws -> String?) {
        guard ready else { return }
        let original = text
        editError = nil
        transformation = Task { [weak self] in
            let result: String?
            do { result = try await change(original) }
            catch {
                if !Task.isCancelled {
                    self?.editError = (error as? AppError)?.message ?? "Could not change the draft."
                }
                result = nil
            }
            guard let self else { return }
            self.transformation = nil
            guard !Task.isCancelled, let result else { return }
            guard self.finder.editor?.hasMarkedText() != true else {
                self.editError = "Finish typing and try again."
                return
            }
            guard result.utf8.count <= Capture.maximumBytes else {
                self.editError = "Over 64 MiB. Shorten the draft and try again."
                return
            }
            self.text = result
        }
    }
}

enum TextTransform: String, CaseIterable {
    case singleLine = "Make Single Line"
    case trim = "Trim Each Line"
    case removeBlank = "Remove Blank Lines"
    case unique = "Remove Duplicate Lines"
    case upper = "UPPERCASE"
    case lower = "lowercase"

    func apply(to text: String) async -> String? {
        guard !Task.isCancelled else { return nil }
        if self == .upper { return text.uppercased() }
        if self == .lower { return text.lowercased() }
        var output = ""
        if self == .singleLine {
            var gap = false
            for character in text {
                if Task.isCancelled { return nil }
                if character.isWhitespace { gap = !output.isEmpty }
                else {
                    if gap { output.append(" "); gap = false }
                    output.append(character)
                }
            }
            return output
        }
        // A pasted table can have millions of blank lines. Process one at a
        // time instead of allocating an array for every line in the draft.
        var seen = Set<Substring>()
        var start = text.startIndex
        var separated = false
        while true {
            if Task.isCancelled { return nil }
            let end = text[start...].firstIndex(where: \.isNewline) ?? text.endIndex
            let line = text[start..<end]
            let keep: Bool
            switch self {
            case .removeBlank: keep = !line.allSatisfy(\.isWhitespace)
            case .unique: keep = seen.insert(line).inserted
            default: keep = true
            }
            if keep {
                if separated { output.append("\n") }
                if self == .trim && !line.isEmpty { output += line.trimmingCharacters(in: .whitespaces) }
                else { output += line }
                separated = true
            }
            if end == text.endIndex { break }
            start = text.index(after: end)
        }
        return output
    }
}

extension Clip {
    var canUsePasteSpecial: Bool {
        canPasteText || kind == .file || (supportsTextExtraction && !recognizedText.isEmpty)
    }
}

// A hidden draft lives only in this process. Do not retain the editor or
// store the text in preferences, the clipboard or the library.
struct HeldDraft {
    let draft: PasteDraft
    let project: UUID?
    let expires: Date

    @MainActor func losesSource(in library: Library, edited: Set<UUID>) -> Bool {
        if let project, !library.projects.contains(where: { $0.id == project }) { return true }
        return draft.ids.contains { library.clips[$0] == nil || edited.contains($0) }
    }
}

extension History {
    func holdDraft(at now: Date = Date()) {
        guard let draft else { return }
        self.draft = nil
        if draft.prepareToResume() {
            heldDraft = HeldDraft(draft: draft, project: project, expires: now.addingTimeInterval(300))
        }
    }

    func expireDraft(at now: Date) {
        if let heldDraft, heldDraft.expires <= now { self.heldDraft = nil }
    }

    func resumeDraft(at now: Date = Date()) {
        expireDraft(at: now)
        guard let heldDraft, draft == nil, projectPicker == nil else { return }
        self.heldDraft = nil
        if project != heldDraft.project { show(heldDraft.project) }
        notice = nil
        draft = heldDraft.draft
    }

    @discardableResult
    func saveDraft() -> Bool {
        guard let draft, draft.ready,
              draft.ids.allSatisfy({ library.clips[$0] != nil }) else { return false }
        do {
            let capture = try Capture.editedText(NSAttributedString(string: draft.text), rich: false)
            guard saveNewItem(capture, preserving: Set(draft.ids)) else { return false }
            self.draft = nil
            return true
        } catch {
            notice = error.localizedDescription
            return false
        }
    }

    func makeDraft(_ ids: [UUID]) throws -> PasteDraft {
        try makeDraft(for: ids.map(PasteItem.clip))
    }

    func makeStackDraft() throws -> PasteDraft {
        let draft = try makeDraft(for: stack.entries)
        draft.stackEntries = Set(stack.entries.map(\.id))
        return draft
    }

    private func makeDraft(for items: [PasteItem]) throws -> PasteDraft {
        guard !items.isEmpty else { throw AppError("Select an item first.") }
        // The initial join inserts one newline between parts. Stop before
        // loading the rest of a selection that already exceeds the limit.
        var remaining = Capture.maximumBytes - (items.count - 1)
        var loaded: [UUID: PasteDraft.Part] = [:]
        let parts = try items.map { item -> PasteDraft.Part in
            let id = item.clipID
            guard let saved = library.clips[id] else { throw AppError("Item no longer available.") }
            let part: PasteDraft.Part
            if let fragment = item.fragment {
                part = PasteDraft.Part(clipID: id, kind: .text, text: fragment)
            } else if let original = loaded[id] {
                // Each occurrence needs its own ID so it can move independently.
                part = PasteDraft.Part(clipID: id, kind: original.kind, text: original.text)
            } else {
                part = try draftPart(for: saved)
                loaded[id] = part
            }
            remaining -= part.text.utf8.count
            guard remaining >= 0 else { throw Capture.oversizedSelection }
            return part
        }
        return try PasteDraft(parts: parts)
    }

    private func draftPart(for saved: Clip) throws -> PasteDraft.Part {
        if saved.supportsTextExtraction && !saved.recognizedText.isEmpty {
            return PasteDraft.Part(clipID: saved.id, kind: saved.kind, text: saved.recognizedText)
        }
        let source = try capture(saved.id)
        let clip = source.clip
        guard clip.canUsePasteSpecial else {
            throw AppError("Select text, files or items with extracted text for Paste Special.")
        }
        if clip.kind == .file {
            let urls = source.payload.fileURLs
            guard !urls.isEmpty else { throw AppError("No file paths found.") }
            return PasteDraft.Part(clipID: clip.id, kind: clip.kind, text: urls.map(\.path).joined(separator: "\n"))
        }
        return PasteDraft.Part(clipID: clip.id, kind: clip.kind, text: clip.text)
    }
}

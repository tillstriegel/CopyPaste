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
    @Published private(set) var separator: Separator = .line
    @Published private(set) var customSeparator = ""
    @Published private(set) var joinError: String?
    @Published var text: String {
        didSet { if joinError != nil { joinError = nil } }
    }
    let finder = DraftFinder()
    private(set) var joined: String
    // Copies made while the editor is open belong to the next paste.
    var stackEntries: Set<UUID> = []

    var ids: [UUID] { parts.map(\.clipID) }
    var hasEdits: Bool { text != joined }

    init(parts: [Part]) throws {
        self.parts = parts
        let initial = try Capture.joinedText(parts.map(\.text))
        joined = initial
        text = initial
    }

    func join(with separator: Separator, custom: String? = nil) {
        guard !hasEdits else { return }
        let gap = separator.value(custom: custom ?? customSeparator)
        do { joined = try Capture.joinedText(parts.map(\.text), separator: gap) }
        catch {
            joinError = "Over 64 MiB. Use a shorter separator."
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
}

enum TextTransform: String, CaseIterable {
    case singleLine = "Make Single Line"
    case trim = "Trim Each Line"
    case removeBlank = "Remove Blank Lines"
    case unique = "Remove Duplicate Lines"
    case upper = "UPPERCASE"
    case lower = "lowercase"

    func apply(to text: String) -> String {
        switch self {
        case .upper: return text.uppercased()
        case .lower: return text.lowercased()
        case .singleLine: return text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        case .trim, .removeBlank, .unique:
            var seen = Set<Substring>()
            let lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
            if self == .trim { return lines.map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: "\n") }
            if self == .removeBlank { return lines.filter { !$0.allSatisfy(\.isWhitespace) }.joined(separator: "\n") }
            return lines.filter { seen.insert($0).inserted }.joined(separator: "\n")
        }
    }
}

extension Clip {
    var canUsePasteSpecial: Bool {
        canPasteText || kind == .file || (supportsTextExtraction && !recognizedText.isEmpty)
    }
}

extension History {
    @discardableResult
    func saveDraft() -> Bool {
        guard let draft, !draft.text.isEmpty, !draft.finder.replacing,
              draft.ids.allSatisfy({ library.clips[$0] != nil }) else { return false }
        do {
            let capture = try Capture.editedText(NSAttributedString(string: draft.text), rich: false)
            guard saveNewText(capture) else { return false }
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

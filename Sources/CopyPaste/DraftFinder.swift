import SwiftUI

// Keep find and replacement text local to this draft, off the shared Find pasteboard.
@MainActor
final class DraftFinder: ObservableObject {
    weak var editor: ClipTextView?
    @Published var visible = false
    @Published var query = ""
    @Published var replacement = ""
    @Published var matchCase = false
    @Published private(set) var status = ""
    @Published private(set) var replacing = false
    private var search: DraftSearch { DraftSearch(query: query, matchCase: matchCase) }

    func toggle() {
        visible.toggle()
        if !visible, let editor { editor.window?.makeFirstResponder(editor) }
    }

    func find(backwards: Bool = false, restart: Bool = false) {
        status = ""
        guard let editor, !query.isEmpty else { return }
        let text = editor.string as NSString
        let selection = editor.selectedRange()
        let start = restart ? 0 : NSMaxRange(selection)
        let rest = backwards ? NSRange(location: 0, length: selection.location)
            : NSRange(location: start, length: text.length - start)
        guard let found = search.match(in: text, range: rest, backwards: backwards)
                ?? search.match(in: text, range: NSRange(location: 0, length: text.length), backwards: backwards) else {
            status = "No matches"
            return
        }
        editor.setSelectedRange(found)
        editor.scrollRangeToVisible(found)
        editor.showFindIndicator(for: found)
    }

    func replace() {
        guard let editor, !query.isEmpty, !replacing else { return }
        let text = editor.string as NSString
        let selected = editor.selectedRange()
        if selected.length > 0, search.match(in: text, range: selected) == selected {
            let keptBytes = editor.string.utf8.count - text.substring(with: selected).utf8.count
            guard replacement.utf8.count <= Capture.maximumBytes - keptBytes else { status = "Over 64 MiB"; return }
            editor.applyDraftEdit(replacement, in: selected)
        }
        find()
    }

    func replaceAll() async {
        guard let editor, !query.isEmpty, !replacing else { return }
        // Take an immutable snapshot. The text view can change during the search.
        let before = NSString(string: editor.string)
        let request = search
        let substitute = replacement
        replacing = true
        defer { replacing = false }
        do {
            let (result, count) = try await request.replacingAll(in: before as String, with: substitute)
            guard !Task.isCancelled, self.editor === editor else { return }
            // Even equivalent spellings can have different UTF-16 ranges.
            guard request == search, substitute.utf8.elementsEqual(replacement.utf8),
                  before.isEqual(to: editor.string), !editor.hasMarkedText() else {
                status = "Changed. Retry."
                return
            }
            guard count > 0 else { status = "No matches"; return }
            editor.applyDraftEdit(result, in: NSRange(location: 0, length: before.length))
            status = "Replaced \(count.formatted())"
        } catch {
            if !Task.isCancelled { status = error.localizedDescription }
        }
    }
}

private struct DraftSearch: Equatable {
    let query: String
    let matchCase: Bool

    func replacingAll(in source: String, with replacement: String) async throws -> (String, Int) {
        let text = source as NSString
        var result = ""
        var offset = 0
        var count = 0
        let bytes = replacement.utf8.count
        while let hit = match(in: text, range: NSRange(location: offset, length: text.length - offset)) {
            try Task.checkCancellation()
            result += text.substring(with: NSRange(location: offset, length: hit.location - offset))
            guard bytes <= Capture.maximumBytes - result.utf8.count else { throw AppError("Over 64 MiB") }
            result += replacement
            offset = NSMaxRange(hit)
            count += 1
        }
        result += text.substring(from: offset)
        guard result.utf8.count <= Capture.maximumBytes else { throw AppError("Over 64 MiB") }
        return (result, count)
    }

    func match(in text: NSString, range: NSRange, backwards: Bool = false) -> NSRange? {
        var options: NSString.CompareOptions = matchCase ? [] : [.caseInsensitive]
        if backwards { options.insert(.backwards) }
        var scope = range
        while scope.length > 0 {
            let hit = text.range(of: query, options: options, range: scope, locale: .current)
            guard hit.location != NSNotFound, hit.length > 0 else { return nil }
            let whole = text.rangeOfComposedCharacterSequences(for: hit)
            if whole == hit { return hit }
            // Never replace only half of a composed character or an emoji.
            if backwards { scope.length = whole.location - scope.location }
            else { scope = NSRange(location: NSMaxRange(whole), length: NSMaxRange(scope) - NSMaxRange(whole)) }
        }
        return nil
    }
}

struct DraftFindBar: View {
    @ObservedObject var finder: DraftFinder
    @FocusState private var searching: Bool
    @State private var work: Task<Void, Never>?
    @State private var compact = false

    var body: some View {
        if finder.visible {
            // Keep the same fields and focus when the shelf moves to a narrower screen.
            let layout = compact ? AnyLayout(VStackLayout(spacing: 6)) : AnyLayout(HStackLayout(spacing: 8))
            layout {
                HStack(spacing: 8) {
                    TextField("Find", text: $finder.query)
                        .frame(minWidth: 120)
                        .focused($searching).onSubmit { finder.find() }
                    Button("Previous", systemImage: "chevron.up") { finder.find(backwards: true) }
                        .labelStyle(.iconOnly).help("Previous match  ⇧⌘G")
                    Button("Next", systemImage: "chevron.down") { finder.find() }
                        .labelStyle(.iconOnly).help("Next match  ⌘G")
                    Toggle("Aa", isOn: $finder.matchCase).toggleStyle(.button).help("Match case")
                        .accessibilityLabel("Match case")
                }
                HStack(spacing: 8) {
                    TextField("Replace with", text: $finder.replacement).onSubmit { finder.replace() }
                        .frame(minWidth: 120)
                    Button("Replace") { finder.replace() }.disabled(finder.query.isEmpty || finder.replacing)
                        .fixedSize()
                    Button("Replace All") { work = Task { await finder.replaceAll() } }
                        .disabled(finder.query.isEmpty || finder.replacing).fixedSize()
                    if finder.replacing { ProgressView().controlSize(.small) }
                    else if !finder.status.isEmpty { Text(finder.status).foregroundStyle(.secondary).fixedSize() }
                    Button("Done") { finder.toggle() }.help("Close find  Esc").fixedSize()
                }
            }
            .onGeometryChange(for: Bool.self) { $0.size.width < 740 } action: { compact = $0 }
            .textFieldStyle(.roundedBorder)
            .onAppear { searching = true }
            .onDisappear { work?.cancel() }
            .onChange(of: finder.query) { finder.find(restart: true) }
            .onChange(of: finder.matchCase) { finder.find(restart: true) }
        }
    }
}

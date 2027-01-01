import AppKit
import Combine

extension Clip {
    // Keep the full field parser out of menu and shelf rendering.
    var hasFieldMarkers: Bool { canPasteText && hasTextMarker("{{") && hasTextMarker("}}") }
}

// Read placeholders only when the user asks. Never parse a supplied value as a field.
struct DraftFields {
    let names: [String]
    private let text: String
    private let matches: [(name: String, range: NSRange)]

    private static let expression = Result {
        let pattern = #"(?<!\{)\{\{([\p{L}\p{M}\p{N}_. -]{1,64})\}\}(?!\})"#
        return try NSRegularExpression(pattern: pattern)
    }

    private static func scan(_ text: String, visit: @escaping (String, NSRange) -> Bool) throws {
        try Task.checkCancellation()
        let source = text as NSString
        let fields = try expression.get()
        fields.enumerateMatches(in: text, options: .reportProgress,
                                range: NSRange(location: 0, length: source.length)) { match, _, stop in
            if Task.isCancelled { stop.pointee = true; return }
            guard let match, match.range == source.rangeOfComposedCharacterSequences(for: match.range) else { return }
            let name = source.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespaces)
            guard let first = name.first, first.isLetter || first.isNumber else { return }
            if !visit(name, match.range) { stop.pointee = true }
        }
        try Task.checkCancellation()
    }

    static func containsField(in text: String) -> Bool {
        var found = false
        try? scan(text) { _, _ in
            found = true
            return false
        }
        return found
    }

    init(_ text: String) async throws {
        var names: [String] = []
        var matches: [(name: String, range: NSRange)] = []
        try Self.scan(text) { name, range in
            if !names.contains(name) { names.append(name) }
            matches.append((name, range))
            return names.count <= 40 && matches.count <= 10_000
        }
        guard names.count <= 40, matches.count <= 10_000 else {
            throw AppError("Use up to 40 field names and 10,000 placeholders per draft.")
        }
        self.text = text
        self.names = names
        self.matches = matches
    }

    func filled(with values: [String: String]) async throws -> String {
        let source = text as NSString
        var parts: [String] = []
        var start = 0
        for match in matches {
            try Task.checkCancellation()
            guard let value = values[match.name], !value.isEmpty else { continue }
            parts.append(source.substring(with: NSRange(location: start, length: match.range.location - start)))
            parts.append(value)
            start = NSMaxRange(match.range)
        }
        parts.append(source.substring(from: start))
        do { return try Capture.joinedText(parts, separator: "") }
        catch { throw Capture.oversizedText }
    }
}

extension PasteDraft {
    func insertField() {
        guard transformation == nil, !finder.replacing, let editor = finder.editor, !editor.hasMarkedText() else { return }
        let selection = editor.selectedRange()
        let marker = "{{Name}}"
        editor.window?.makeFirstResponder(editor)
        editor.applyDraftEdit(marker, in: selection)
        editor.setSelectedRange(NSRange(location: selection.location + 2, length: 4))
    }
}

extension AppController {
    func fillDraftFields() {
        guard !dialogOpen, let draft = history.draft, draft.finder.editor?.hasMarkedText() != true else { return }
        draft.transform { [weak self, weak draft] text in
            let fields = try await DraftFields(text)
            guard let self, let draft, self.history.draft === draft, !Task.isCancelled else { return nil }
            guard !fields.names.isEmpty else { throw AppError("Add a field such as {{Name}} first.") }
            let form = DraftFieldForm(names: fields.names)
            var message = "Each value fills every matching field. Leave a field blank to keep its placeholder."
            defer {
                form.clear()
                if self.history.draft === draft { self.panel.makeFirstResponder(draft.finder.editor) }
            }
            while !Task.isCancelled, self.panel.isVisible, self.history.draft === draft {
                // Automatic cleanup can close the draft while the dialog is open.
                let changes = self.history.$draft.dropFirst().sink { [weak self] _ in self?.cancelPendingDecision() }
                let apply = self.prompt("Fill In Fields", message: message, action: "Apply",
                                        accessory: form.accessory, responder: form.inputs.first)
                changes.cancel()
                guard apply, self.history.draft === draft else { return nil }
                do { return try await fields.filled(with: form.values) }
                catch let error as AppError where error == Capture.oversizedText {
                    message = "Over 64 MiB. Shorten the values and try again."
                }
            }
            return nil
        }
    }
}

final class DraftFieldForm: NSView {
    let inputs: [NSTextField]
    private let names: [String]
    private let rowHeight: CGFloat = 34

    override var isFlipped: Bool { true }

    init(names: [String]) {
        self.names = names
        inputs = names.map { _ in NSTextField() }
        super.init(frame: NSRect(x: 0, y: 0, width: 424, height: CGFloat(names.count) * rowHeight))
        for (index, name) in names.enumerated() {
            let y = CGFloat(index) * rowHeight
            let label = NSTextField(labelWithString: name)
            label.frame = NSRect(x: 0, y: y + 6, width: 138, height: 20)
            label.alignment = .right
            label.lineBreakMode = .byTruncatingTail
            label.toolTip = name
            addSubview(label)
            let field = inputs[index]
            field.frame = NSRect(x: 148, y: y + 3, width: 268, height: 26)
            field.setAccessibilityLabel(name)
            field.cell?.usesSingleLineMode = true
            addSubview(field)
        }
    }

    required init?(coder: NSCoder) { nil }

    // AppKit skips fields outside the visible part of a scroll view.
    func move(from input: NSTextField, backwards: Bool) -> Bool {
        guard let window, let current = inputs.firstIndex(of: input) else { return false }
        let next = current + (backwards ? -1 : 1)
        guard inputs.indices.contains(next) else { return false }
        let field = inputs[next]
        field.scrollToVisible(field.bounds.insetBy(dx: 0, dy: -3))
        return window.makeFirstResponder(field)
    }

    var accessory: NSView {
        guard inputs.count > 8 else { return self }
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: frame.width + 18, height: 8 * rowHeight))
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.documentView = self
        return scroll
    }

    var values: [String: String] {
        Dictionary(uniqueKeysWithValues: zip(names, inputs.map(\.stringValue)))
    }

    func clear() {
        for field in inputs {
            field.abortEditing()
            field.stringValue = ""
        }
    }
}

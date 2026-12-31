import AppKit
import Testing
@testable import CopyPaste

@MainActor @Test func fillFieldsFollowsTheSelectionAndEditsToTheSameClip() throws {
    try withHistory { history, _ in
        let message = try #require(history.add(.text("Welcome {{Guest}}")))
        let note = try #require(history.add(.text("Welcome {{")))
        history.select(note)
        #expect(!history.canFillFields)
        history.select(message)
        #expect(history.canFillFields)
        history.select(note, extend: true)
        #expect(!history.canFillFields)
        history.select(message)
        try #require(history.replace(message, with: .text("Welcome Maya")))
        #expect(history.selected == [message] && !history.canFillFields)
        history.undo()
        #expect(history.selected == [message] && history.canFillFields)
    }
}

@MainActor @Test func insertFieldReplacesTheSelectionAndSelectsJustTheName() throws {
    let text = "👋 Hello 👩‍💻!"
    let draft = try PasteDraft(parts: [.init(clipID: UUID(), kind: .text, text: text)])
    let editor = ClipTextView()
    editor.string = text
    draft.finder.editor = editor
    editor.setSelectedRange((text as NSString).range(of: "👩‍💻"))
    draft.insertField()
    #expect(editor.string == "👋 Hello {{Name}}!")
    #expect((editor.string as NSString).substring(with: editor.selectedRange()) == "Name")
}

@Test func fillFieldsUsesTheFirstAppearanceAndOneLiteralValuePerName() async throws {
    let source = "Hello {{ Name }}, {{Place}} is ready for {{Name}}. {{name}}"
    let fields = try await DraftFields(source)
    #expect(fields.names == ["Name", "Place", "name"])
    let filled = try await fields.filled(with: ["Name": "{{Place}} 👋", "Place": "$1\\west", "name": ""])
    #expect(filled == "Hello {{Place}} 👋, $1\\west is ready for {{Place}} 👋. {{name}}")
    #expect(try await fields.filled(with: [:]) == source)
}

@Test func fillingFieldsPreservesUnicodeAndIgnoresOtherBraceSyntax() async throws {
    let source = "👩‍💻 {{Café}} {{Cafe\u{301}}} {{会場}} {{Start time}} {{2026-03}}"
    let plain = "{{{raw}}} {{}} {{ }} {{a\nb}} {{one/two}} {{=1+1}} {{old}}́"
    let fields = try await DraftFields(source + "\n" + plain)
    #expect(fields.names == ["Café", "会場", "Start time", "2026-03"])
    let text = try await fields.filled(with: ["Café": "☕️", "会場": "青山", "Start time": "9:45"])
    #expect(text.utf8.elementsEqual(("👩‍💻 ☕️ ☕️ 青山 9:45 {{2026-03}}\n" + plain).utf8))
    #expect(try await DraftFields(plain).names.isEmpty)
}

@Test func draftFieldsCheckRepeatedValuesBeforeBuildingTheResult() async throws {
    let fields = try await DraftFields(String(repeating: "{{note}}", count: 1025))
    let paste = String(repeating: "🌊", count: 16_384)
    await #expect(throws: AppError.self) { try await fields.filled(with: ["note": paste]) }
    #expect(try await fields.filled(with: ["note": "🗒️"]) == String(repeating: "🗒️", count: 1025))
}

@Test func draftFieldsRejectExcessInputAndRespectCancellation() async throws {
    let names = (0...40).map { "{{field\($0)}}" }.joined()
    await #expect(throws: AppError.self) { try await DraftFields(names) }
    await #expect(throws: AppError.self) { try await DraftFields(String(repeating: "{{a}}", count: 10_001)) }
    let task = Task {
        withUnsafeCurrentTask { $0?.cancel() }
        return try await DraftFields("Hello {{Name}}")
    }
    await #expect(throws: CancellationError.self) { try await task.value }
}

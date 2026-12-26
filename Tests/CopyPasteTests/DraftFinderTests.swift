import AppKit
import Testing
@testable import CopyPaste

@MainActor @Test func replaceLeavesComposedCharactersIntactAndUsesLiteralReplacementText() async {
    let editor = ClipTextView()
    let finder = DraftFinder()
    finder.editor = editor
    editor.string = "👩‍💻 👩👩 👩‍💻"
    finder.query = "👩"
    finder.replacement = "$1"
    await finder.replaceAll()
    #expect(editor.string == "👩‍💻 $1$1 👩‍💻")
    editor.string = "Café · cafe\u{301} · cafe"
    finder.query = "café"
    finder.replacement = "library"
    await finder.replaceAll()
    #expect(editor.string == "library · library · cafe")
}

@MainActor @Test func replaceFindsBeforeEditingAndCanRemoveEveryOccurrence() async {
    let editor = ClipTextView()
    let finder = DraftFinder()
    finder.editor = editor
    editor.string = "Word 1 • Word 2"
    finder.query = "Word "
    editor.setSelectedRange(NSRange(location: 5, length: 1))
    finder.replace()
    #expect(editor.string == "Word 1 • Word 2")
    #expect(editor.selectedRange() == NSRange(location: 9, length: 5))
    await finder.replaceAll()
    #expect(editor.string == "1 • 2")
    finder.query = "missing"
    await finder.replaceAll()
    #expect(editor.string == "1 • 2" && finder.status == "No matches")
    finder.query = ""
    finder.replacement = "insert"
    await finder.replaceAll()
    #expect(editor.string == "1 • 2")
}

@MainActor @Test func replaceAllDoesNotOverwriteNewEditsOrApplyAfterCancellation() async {
    let editor = ClipTextView()
    let finder = DraftFinder()
    finder.editor = editor
    finder.query = "name"
    finder.replacement = "title"
    let text = String(repeating: "name · ", count: 10_000)
    editor.string = text
    let typing = Task { @MainActor in editor.string = "New edits" }
    await finder.replaceAll()
    await typing.value
    #expect(editor.string == "New edits" && finder.status == "Changed. Retry.")
    editor.string = text
    let operation = Task { await finder.replaceAll() }
    operation.cancel()
    await operation.value
    #expect(!finder.replacing && editor.string == text)
}

@MainActor @Test func replaceAllKeepsTypingThatDoesNotChangeTheDocumentLength() async {
    let editor = ClipTextView()
    let finder = DraftFinder()
    finder.editor = editor
    finder.query = "name"
    finder.replacement = "title"
    let text = String(repeating: "name · ", count: 1000)
    editor.string = text + "Monday"
    let typing = Task { @MainActor in
        editor.insertText("Friday", replacementRange: NSRange(location: text.utf16.count, length: 6))
    }
    await finder.replaceAll()
    await typing.value
    #expect(finder.status == "Changed. Retry.")
    #expect(editor.string.hasPrefix("name · ") && editor.string.hasSuffix("Friday"))
    #expect(editor.selectedRange() == NSRange(location: text.utf16.count + 6, length: 0))
}

@MainActor @Test func replaceAllChecksExactTextBeforeUsingAnOldUTF16Range() async {
    let editor = ClipTextView()
    let finder = DraftFinder()
    finder.editor = editor
    finder.query = "name"
    finder.replacement = "Café"
    let text = String(repeating: "name · ", count: 1000)
    let updated = text + "Cafe\u{301}"
    editor.string = text + "Café"
    let typing = Task { @MainActor in editor.string = updated }
    await finder.replaceAll()
    await typing.value
    #expect(editor.string.utf8.elementsEqual(updated.utf8))
    #expect(finder.status == "Changed. Retry.")
    let correcting = Task { @MainActor in finder.replacement = "Cafe\u{301}" }
    await finder.replaceAll()
    await correcting.value
    #expect(editor.string.utf8.elementsEqual(updated.utf8))
    #expect(finder.status == "Changed. Retry.")
}

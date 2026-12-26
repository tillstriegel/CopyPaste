import AppKit
import Testing
@testable import CopyPaste

@MainActor @Test func repeatedDraftItemsMoveIndependently() throws {
    try withHistory { history, _ in
        let a = try #require(history.add(.text("One")))
        let b = try #require(history.add(.text("Two")))
        let draft = try history.makeDraft([a, b, a])
        let last = try #require(draft.parts.last)
        #expect(last.id != draft.parts.first?.id)
        draft.move(last.id, by: -1)
        #expect(draft.ids == [a, a, b])
        #expect(draft.text == "One\nOne\nTwo")
    }
}

@MainActor @Test func reorderJoinAndProtectEdits() throws {
    try withHistory { history, board in
        let a = try #require(history.add(.text("One")))
        let b = try #require(history.add(.text("Two")))
        let c = try #require(history.add(.text("Three")))
        let version = board.changeCount
        let draft = try history.makeDraft([a, b, c])
        #expect(draft.text == "One\nTwo\nThree")
        draft.move(draft.parts[1].id, by: -1)
        draft.join(with: .comma)
        #expect(draft.text == "Two, One, Three")
        draft.reverse()
        draft.join(with: .custom, custom: " • ")
        #expect(draft.text == "Three • One • Two")
        draft.text = "A manual change"
        draft.join(with: .tab)
        draft.reverse()
        draft.move(draft.parts[1].id, by: -1)
        #expect(draft.ids == [c, a, b])
        #expect(draft.text == "A manual change")
        draft.resetEdits()
        #expect(draft.text == "Three • One • Two")
        draft.join(with: .paragraph)
        #expect(draft.text == "Three\n\nOne\n\nTwo")
        #expect(board.changeCount == version)
    }
}

@MainActor @Test func pasteSpecialChangesOnlyRecency() throws {
    try withHistory { history, board in
        let project = Project(name: "Travel", color: 3)
        history.change { $0.projects = [project] }
        let a = try #require(history.add(.text("Oslo"), to: project.id))
        let b = try #require(history.add(.text("Hamburg"), to: project.id))
        let c = try #require(history.add(.text("Unrelated")))
        let before = history.library
        let draft = try history.makeDraft([a, b])
        draft.reverse()
        draft.join(with: .custom, custom: " → ")
        draft.text += " ✈︎"
        #expect(history.write(draft.ids, plain: true, copyOnly: true, asText: draft.text) == board.changeCount)
        #expect(history.library == before)
        #expect(board.string(forType: .string) == "Hamburg → Oslo ✈︎")
        #expect(history.write(draft.ids, plain: true, asText: draft.text) == board.changeCount)
        history.poll(source: .local)
        #expect(try Capture.read(board, source: .local, excluded: []) == nil)
        #expect(history.results.map(\.id) == [b, a, c])
        let persisted = try history.store.load()
        #expect(persisted.projects == before.projects)
        #expect(persisted.clips[a]?.date == before.clips[a]?.date)
        #expect(persisted.clips.count == 3)
        #expect(try history.capture(a).payload == Capture.text("Oslo").payload)
        #expect(try history.capture(b).payload == Capture.text("Hamburg").payload)
    }
}

@MainActor @Test func pasteSpecialUsesImageTextAndFilePaths() throws {
    try withHistory { history, board in
        history.indexImages = false
        let image = Payload(items: [[Format(type: NSPasteboard.PasteboardType.png.rawValue, data: Data([1]))]])
        let id = try #require(history.add(Capture.describe(image, source: .local)))
        #expect(throws: AppError.self) { try history.makeDraft([id]) }
        history.change { $0.clips[id]?.recognizedText = "Image text" }
        let urls = ["/tmp/Notes one.txt", "/tmp/Å.pdf"].map { URL(fileURLWithPath: $0) }
        board.clearContents()
        #expect(board.writeObjects(urls as [NSURL]))
        let files = try #require(try Capture.read(board, source: .local, excluded: []))
        let group = try #require(history.add(files))
        let draft = try history.makeDraft([id, group])
        #expect(draft.text == "Image text\n/tmp/Notes one.txt\n/tmp/Å.pdf")
        let version = board.changeCount
        history.draft = draft
        history.change { $0.delete([group]) }
        #expect(history.draft == nil)
        #expect(history.write(draft.ids, plain: true, asText: draft.text) == nil)
        #expect(history.write([id], plain: true, asText: "") == nil)
        #expect(board.changeCount == version)
    }
}

@Test func plainTextTransformsPreserveUsefulWhitespaceAndOrder() {
    let lines = "   one  \r\n\r\n two \n\t \n two "
    #expect(TextTransform.singleLine.apply(to: lines) == "one two two")
    #expect(TextTransform.trim.apply(to: lines) == "one\n\ntwo\n\ntwo")
    #expect(TextTransform.removeBlank.apply(to: lines) == "   one  \n two \n two ")
    #expect(TextTransform.unique.apply(to: "Ü\né\nÜ\nu\né") == "Ü\né\nu")
    #expect(TextTransform.upper.apply(to: "Straße") == "STRASSE")
    #expect(TextTransform.lower.apply(to: "Ω BLUE") == "ω blue")
}

@MainActor @Test func saveCombinedDraftInAProjectWithoutPastingOrConsumingTheStack() throws {
    try withHistory { history, board in
        let project = Project(name: "Book", color: 2)
        history.change { $0.projects = [project] }
        let a = try #require(history.add(.text("Title"), to: project.id))
        let b = try #require(history.add(.text("Summary"), to: project.id))
        history.show(project.id)
        history.filter.query = "title"
        let before = history.library
        let version = board.changeCount
        history.stack.add([b, a, b])
        let draft = try history.makeDraft(history.stack.ids)
        draft.stackEntries = Set(history.stack.entries.map(\.id))
        draft.join(with: .custom, custom: " • ")
        history.draft = draft
        #expect(history.saveDraft())
        let saved = try #require(history.cursor)
        #expect(history.project == project.id && history.filter == Filter() && history.draft == nil)
        #expect(history.results.map(\.id) == [a, b, saved])
        #expect(history.library.clips[saved]?.text == "Summary • Title • Summary")
        #expect(history.library.clips[saved]?.lastPasted == nil)
        #expect(history.stack.ids == [b, a, b] && board.changeCount == version)
        #expect(try history.store.load() == history.library)
        history.undo()
        #expect(history.library == before && history.stack.ids == [b, a, b])
        history.redo()
        #expect(history.library.projects.first?.members == [a, b, saved])
    }
}

@MainActor @Test func duplicateDraftUsesExistingCopyAndKeepsMetadataAndPinOrder() throws {
    try withHistory { history, board in
        let first = Project(name: "Review", color: 1)
        let second = Project(name: "Publication", color: 2)
        history.change { $0.projects = [first, second] }
        let existing = try #require(history.add(.text("Ready"), to: first.id))
        let other = try #require(history.add(.text("Waiting"), to: first.id))
        history.change { $0.clips[existing]?.title = "Approved" }
        let before = history.library
        let version = board.changeCount
        history.show(first.id)
        history.draft = try history.makeDraft([other])
        history.draft?.text = "Ready"
        #expect(history.saveDraft())
        #expect(history.cursor == existing && history.library == before)
        history.show(second.id)
        history.draft = try history.makeDraft([existing])
        #expect(history.saveDraft())
        #expect(history.results.map(\.id) == [existing] && history.library.clips == before.clips)
        history.undo()
        #expect(history.library == before)
        history.prune(clear: true)
        history.show(nil)
        history.draft = try history.makeDraft([existing])
        #expect(history.saveDraft())
        #expect(history.project == first.id && history.cursor == existing)
        #expect(history.library.clips[existing]?.inHistory == false && board.changeCount == version)
    }
}

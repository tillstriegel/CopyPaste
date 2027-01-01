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

@MainActor @Test func anInterruptedDraftKeepsEditsAndSaveDestinationOnlyInMemory() throws {
    try withHistory { history, board in
        let a = try #require(history.add(.text("One")))
        let b = try #require(history.add(.text("Two")))
        let project = Project(name: "Saved", color: 2, members: [a, b])
        history.change { $0.projects.append(project) }
        history.show(project.id)
        let now = Date()
        let before = history.library
        let version = board.changeCount
        let draft = try history.makeDraft([a, b])
        history.draft = draft
        draft.reverse()
        draft.join(with: .custom, custom: " • ")
        draft.text += " edited"
        draft.finder.query = "Private search"
        history.holdDraft(at: now)
        history.show(nil)
        #expect(history.draft == nil && board.changeCount == version)
        let reopened = try History(store: history.store, board: board, defaults: history.defaults)
        #expect(reopened.library == before && reopened.draft == nil && reopened.heldDraft == nil)
        history.resumeDraft(at: now.addingTimeInterval(299))
        #expect(history.heldDraft == nil && history.project == project.id)
        #expect(history.draft?.text == "Two • One edited" && history.draft?.finder.query == "")
        #expect(history.draft?.customSeparator == " • " && history.draft?.ids == [b, a])
        #expect(history.saveDraft() && board.changeCount == version)
        #expect(history.results.map(\.text) == ["One", "Two", "Two • One edited"])
        #expect(history.cursor == history.results.last?.id)
    }
}

@MainActor @Test func leaveUnchangedDraftAloneAndExpireAnInterruptedReorder() throws {
    try withHistory { history, _ in
        let ids = try ["One", "Two"].map { value in try #require(history.add(.text(value))) }
        let now = Date()
        history.draft = try history.makeDraft(ids)
        history.holdDraft(at: now)
        #expect(history.draft == nil && history.heldDraft == nil)
        history.draft = try history.makeDraft(ids)
        history.draft?.reverse()
        history.holdDraft(at: now)
        #expect(history.heldDraft?.draft.text == "Two\nOne")
        history.resumeDraft(at: now.addingTimeInterval(300))
        #expect(history.draft == nil && history.heldDraft == nil)
        history.draft = try history.makeDraft(ids)
        history.draft?.join(with: .tab)
        history.holdDraft(at: now)
        history.expireDraft(at: now.addingTimeInterval(301))
        #expect(history.heldDraft == nil)
    }
}

@MainActor @Test func aHeldStackDraftKeepsNewCopiesButCannotRestoreRemovedFields() throws {
    try withHistory { history, _ in
        let id = try #require(history.add(.text("One")))
        history.stack.add([id])
        history.draft = try history.makeStackDraft()
        history.draft?.text = "Changed"
        history.holdDraft()
        history.stack.add([id])
        #expect(history.heldDraft != nil)
        history.stack.remove(history.stack.entries[0].id)
        #expect(history.heldDraft == nil)
        history.stack.undo()
        history.resumeDraft()
        #expect(history.draft == nil)
    }
}

@MainActor @Test func changingOnlyTheEncodingOfAnAccentCountsAsAnEdit() throws {
    try withHistory { history, board in
        let id = try #require(history.add(.text("Café")))
        let draft = try history.makeDraft([id])
        history.draft = draft
        let decomposed = "Cafe\u{301}"
        draft.text = decomposed
        #expect(draft.hasEdits)
        history.holdDraft()
        history.resumeDraft()
        #expect(history.draft?.text.utf8.elementsEqual(decomposed.utf8) == true)
        #expect(history.write([id], plain: true, copyOnly: true, asText: draft.text) != nil)
        #expect(board.string(forType: .string)?.utf8.elementsEqual(decomposed.utf8) == true)
        draft.resetEdits()
        #expect(!draft.hasEdits && draft.text.utf8.elementsEqual("Café".utf8))
    }
}

@MainActor @Test func changingTheOrderOfAccentsAtTheEndOfANoteKeepsTheEdit() throws {
    let prefix = String(repeating: "Author\n", count: 40_000) + "\0"
    let original = prefix + "a\u{301}\u{327}"
    let changed = prefix + "a\u{327}\u{301}"
    let draft = try PasteDraft(parts: [.init(clipID: UUID(), kind: .text, text: original)])
    draft.text = changed
    // Both strings have the same size and compare equal as Swift strings.
    #expect(draft.hasEdits)
    draft.join(with: .paragraph)
    #expect(draft.text.utf8.elementsEqual(changed.utf8))
    draft.resetEdits()
    #expect(!draft.hasEdits && draft.text.utf8.elementsEqual(original.utf8))
}

@MainActor @Test func deletingTheDraftProjectOrTheSourceCancelsRecoveryEvenAfterUndo() throws {
    try withHistory { history, _ in
        history.confirmEdit = { $0 == .discardDraft }
        let id = try #require(history.add(.text("First")))
        let project = Project(name: "Book", color: 2, members: [id])
        history.change { $0.projects.append(project) }
        history.show(project.id)
        history.draft = try history.makeDraft([id])
        history.draft?.text += " version"
        history.holdDraft()
        #expect(history.change { $0.removeProject(project.id) })
        history.undo()
        #expect(history.heldDraft == nil && history.library.clips[id] != nil)
        history.draft = try history.makeDraft([id])
        history.draft?.text += " page"
        history.holdDraft()
        #expect(history.change { $0.delete([id]) })
        history.undo()
        history.resumeDraft()
        #expect(history.draft == nil && history.heldDraft == nil)
    }
}

@MainActor @Test func aHiddenDraftSurvivesRemovingAPinAndCancellingDeletionOfItsLastSource() throws {
    try withHistory { history, board in
        let id = try #require(history.add(.text("First")))
        let project = Project(name: "Book", color: 2, members: [id])
        history.change { $0.projects.append(project) }
        history.draft = try history.makeDraft([id])
        history.draft?.text = "Unfinished page"
        history.holdDraft()
        let version = board.changeCount
        var warnings: [EditHistory.Warning] = []
        history.confirmEdit = { warnings.append($0); return false }
        history.remove([id]) { _, _ in .history }
        #expect(history.library.clips[id]?.inHistory == false && warnings.isEmpty)
        history.show(project.id)
        let original = history.library
        history.remove([id]) { _, _ in Issue.record("Only unpin the item"); return nil }
        #expect(warnings == [.discardDraft])
        #expect(history.library == original && history.canUndo && !history.canRedo)
        #expect(try history.store.load() == original)
        history.resumeDraft()
        #expect(history.draft?.text == "Unfinished page" && board.changeCount == version)
    }
}

@MainActor @Test func aDraftWarningCannotOverwriteANewCopyOrConsumeRedoOnCancel() throws {
    try withHistory { history, _ in
        let id = try #require(history.add(.text("First")))
        history.change { $0.delete([id]) }
        history.undo()
        history.draft = try history.makeDraft([id])
        history.draft?.text = "My edits"
        history.holdDraft()
        history.confirmEdit = { warning in
            #expect(warning == .discardDraft)
            return false
        }
        history.redo()
        #expect(history.canRedo && history.heldDraft?.draft.text == "My edits")
        history.confirmEdit = { [unowned history] _ in
            history.add(.text("A new copy"))
            return true
        }
        #expect(!history.replace(id, with: .text("Replacement")))
        #expect(history.results.map(\.text) == ["A new copy", "First"])
        #expect(history.heldDraft?.draft.text == "My edits")
        #expect(try history.store.load() == history.library)
    }
}

@MainActor @Test func undoWarnsBeforeARestoredClipPushesADraftSourceOutOfHistory() throws {
    try withHistory { history, _ in
        let id = try #require(history.add(.text("First")))
        let newer = try #require(history.add(.text("Second")))
        history.change { $0.delete([newer]) }
        history.limits = HistoryLimits(days: 0, count: 1)
        history.draft = try history.makeDraft([id])
        history.draft?.text = "My edits"
        history.holdDraft()
        var asked = false
        history.confirmEdit = { warning in
            asked = warning == .discardDraft
            return false
        }
        history.undo()
        #expect(asked && history.canUndo && history.heldDraft?.draft.text == "My edits")
        #expect(history.results.map(\.id) == [id])
        history.confirmEdit = { $0 == .discardDraft }
        history.undo()
        #expect(history.heldDraft == nil && !history.canRedo && history.results.map(\.id) == [newer])
    }
}

@MainActor @Test func aNewCopyCanExpireADraftSourceWithoutOpeningADialog() throws {
    try withHistory { history, _ in
        history.limits = HistoryLimits(days: 0, count: 1)
        let id = try #require(history.add(.text("First")))
        history.draft = try history.makeDraft([id])
        history.draft?.text = "My edits"
        history.holdDraft()
        history.confirmEdit = { _ in Issue.record("Capture must not open a dialog"); return false }
        let next = try #require(history.add(.text("Second")))
        #expect(history.heldDraft == nil && history.results.map(\.id) == [next])
    }
}

@MainActor @Test func cleanupCannotLeaveAPrivateDraftBehind() throws {
    try withHistory { history, _ in
        let id = try #require(history.add(.text("Original")))
        let project = Project(name: "Saved", color: 1, members: [id])
        history.change { $0.projects.append(project) }
        history.show(project.id)
        history.draft = try history.makeDraft([id])
        history.draft?.text = "First edit"
        history.holdDraft()
        #expect(!history.clean(.clear(CleanupFilter())) { _ in false })
        #expect(history.heldDraft != nil)
        history.prune(clear: true)
        #expect(history.heldDraft == nil && history.results.first?.id == id)
        history.draft = try history.makeDraft([id])
        history.draft?.text = "Second edit"
        history.holdDraft()
        #expect(!history.clean(.clear(CleanupFilter())) { $0.ids.isEmpty == false })
        #expect(history.heldDraft != nil)
        #expect(history.clean(.clear(CleanupFilter(kind: .image))) { _ in false })
        #expect(history.heldDraft != nil)
        history.confirmEdit = { $0 == .discardDraft }
        #expect(history.replace(id, with: .text("New original")))
        history.undo()
        history.resumeDraft()
        #expect(history.draft == nil)
    }
}

@MainActor @Test func oversizedSeparatorLeavesTheDraftUsableAndAValidJoinClearsTheError() throws {
    let part = PasteDraft.Part(clipID: UUID(), kind: .text, text: "A")
    let draft = try PasteDraft(parts: Array(repeating: part, count: 1025))
    let original = draft.text
    let separator = String(repeating: "🌻", count: 16_384)
    draft.join(with: .custom, custom: separator)
    #expect(draft.editError != nil && draft.text == original && !draft.hasEdits)
    #expect(draft.separator == .line && draft.customSeparator.isEmpty)
    draft.join(with: .custom, custom: " • ")
    #expect(draft.editError == nil && draft.text.hasPrefix("A • A") && !draft.hasEdits)
}

@MainActor @Test func oversizedStackAndDragKeepTheOriginalClipboardAndAllOccurrences() throws {
    try withHistory { history, board in
        let id = try #require(history.add(.text(String(repeating: "a", count: 64 * 1024))))
        let ids = Array(repeating: id, count: 1025)
        history.stack.add(ids)
        let version = board.changeCount
        let original = history.library
        #expect(!history.takeFromStack(nil))
        #expect(history.stackError == Capture.oversizedSelection.message && history.stack.ids == ids)
        #expect(throws: Capture.oversizedSelection) { try history.makeStackDraft() }
        #expect(throws: Capture.oversizedSelection) { try history.dragItems(ids, at: .zero) }
        #expect(board.changeCount == version && history.library == original)
        let first = try #require(history.stack.entries.first?.id)
        #expect(history.takeFromStack(first))
        #expect(history.stackError == nil && history.notice == nil && history.stack.entries.count == 1024)
        #expect(board.string(forType: .string)?.utf8.count == 64 * 1024)
    }
}

@MainActor @Test func plainTextPasteCountsOnlyTheFormatsItUses() throws {
    try withHistory { history, board in
        let hidden = Format(type: "org.example.extra", data: Data(repeating: 1, count: 64 * 1024))
        let payload = Payload(items: [Capture.text("A").payload.items[0] + [hidden]])
        let id = try #require(history.add(Capture.describe(payload, source: .local)))
        let ids = Array(repeating: id, count: 1024)
        let version = board.changeCount
        #expect(history.write(ids, plain: false) == nil && board.changeCount == version)
        #expect(history.write(ids, plain: true) != nil)
        #expect(board.string(forType: .string) == Array(repeating: "A", count: ids.count).joined(separator: "\n"))
        #expect(try history.capture(id).payload == payload)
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

@Test func plainTextTransformsPreserveUsefulWhitespaceAndOrder() async {
    let lines = "   one  \r\n\r\n two \n\t \n two "
    #expect(await TextTransform.singleLine.apply(to: lines) == "one two two")
    #expect(await TextTransform.trim.apply(to: lines) == "one\n\ntwo\n\ntwo")
    #expect(await TextTransform.removeBlank.apply(to: lines) == "   one  \n two \n two ")
    #expect(await TextTransform.unique.apply(to: "Ü\né\nÜ\nu\né") == "Ü\né\nu")
    #expect(await TextTransform.upper.apply(to: "Straße") == "STRASSE")
    #expect(await TextTransform.lower.apply(to: "Ω BLUE") == "ω blue")
    #expect(await TextTransform.trim.apply(to: "\n\r\n a\u{2028} \t") == "\n\na\n")
    #expect(await TextTransform.unique.apply(to: "\nfirst\n\nlast\n") == "\nfirst\nlast")
}

@MainActor @Test func aPendingTransformCannotOverwriteTypingOrSaveTheOldDraft() async throws {
    try await withAsyncHistory { history in
        let text = String(repeating: "  Long line  \n", count: 10_000)
        let id = try #require(history.add(.text(text)))
        let draft = try history.makeDraft([id])
        history.draft = draft
        draft.transform(.trim)
        #expect(!draft.ready && !history.saveDraft())
        draft.text = "New edits"
        await draft.transformation?.value
        #expect(draft.ready && draft.text == "New edits")
        draft.transform(.upper)
        draft.transformation?.cancel()
        await draft.transformation?.value
        #expect(draft.ready && draft.text == "New edits")
        draft.transform(.upper)
        await draft.transformation?.value
        #expect(draft.ready && draft.text == "NEW EDITS" && history.library.clips[id]?.text == text)
    }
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
        let draft = try history.makeStackDraft()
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

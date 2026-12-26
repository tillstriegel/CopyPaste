import AppKit
import Testing
@testable import CopyPaste

@MainActor @Test func undoSeveralEditsWithoutLosingAnUnrelatedCopy() throws {
    try withHistory { history, board in
        let first = try #require(history.add(.text("Original")))
        let second = try #require(history.add(.text("Other")))
        let project = Project(name: "Saved", color: 2, members: [first, second])
        history.change { $0.projects = [project] }
        history.change { $0.clips[first]?.title = "Title" }
        history.replace(first, with: .text("Edited"))
        history.change { $0.delete([second]) }
        board.clearContents()
        board.setString("Newer copy", forType: .string)
        history.poll(source: .local)
        let latest = try #require(history.results.first?.id)
        #expect(history.canUndoDelete)
        history.undo()
        #expect(history.selected == [second] && !history.canUndoDelete)
        #expect(history.library.projects == [project])
        #expect(try history.capture(second).clip.text == "Other")
        #expect(history.write([first], plain: false) != nil)
        history.undo()
        #expect(try history.capture(first).payload == Capture.text("Original").payload)
        #expect(history.library.clips[first]?.title == "Title")
        history.undo()
        #expect(history.library.clips[first]?.title == "")
        #expect(history.results.map(\.id) == [first, latest, second])
        #expect(history.library.clips[latest]?.text == "Newer copy")
        #expect(try history.store.load() == history.library)
        history.redo()
        history.redo()
        history.redo()
        #expect(history.library.clips[first]?.title == "Title")
        #expect(try history.capture(first).payload == Capture.text("Edited").payload)
        #expect(history.results.map(\.id) == [first, latest])
        #expect(history.library.projects.first?.members == [first])
        #expect(!history.canRedo && history.canUndo)
        history.undo()
        history.change { $0.clips[second]?.title = "Keep this instead" }
        #expect(!history.canRedo)
        history.redo()
        #expect(history.library.clips[second]?.title == "Keep this instead")
        #expect(try history.store.load() == history.library)
    }
}

@MainActor @Test func undoingManualCreationRemovesOnlyThatClipAndItsPin() throws {
    try withHistory { history, _ in
        let project = Project(name: "Saved", color: 2)
        history.change { $0.projects = [project] }
        let id = try #require(history.add(.text("Note"), to: project.id, manual: true))
        let later = try #require(history.add(.text("Newer copy")))
        history.undo()
        #expect(history.library.projects == [project] && history.results.map(\.id) == [later])
        #expect(throws: AppError.self) { try history.store.payload(id) }
        history.redo()
        #expect(history.library.projects.first?.members == [id])
        #expect(try history.capture(id).clip.text == "Note")
        #expect(history.results.map(\.id) == [later, id])
    }
}

@MainActor @Test func unpinningKeepsItemsInHistoryOrAnotherProject() throws {
    try withHistory { history, _ in
        let last = try #require(history.add(.text("Only in Inbox")))
        let shared = try #require(history.add(.text("Shared")))
        let recent = try #require(history.add(.text("Recent")))
        let inbox = Project(name: "Inbox", color: 2, members: [last, shared, recent])
        let saved = Project(name: "Saved", color: 3, members: [shared])
        history.change {
            $0.projects = [inbox, saved]
            $0.removeFromHistory([last, shared])
        }
        let before = history.library
        history.change { $0.unpin(Set(inbox.members), from: inbox.id) }
        #expect(Set(history.library.clips.keys) == [shared, recent])
        #expect(throws: AppError.self) { try history.store.payload(last) }
        history.undo()
        #expect(history.library == before)
        #expect(try history.capture(last).clip.text == "Only in Inbox")
        // Pinning the same item again has no effect and must not clear Redo.
        #expect(history.change { try $0.addToProject([shared], to: saved.id) })
        history.redo()
        #expect(history.library.projects.first?.members.isEmpty == true)
        #expect(history.library.projects.last == saved)
        #expect(Set(history.library.clips.keys) == [shared, recent])
        #expect(try history.store.load() == history.library)
    }
}

@MainActor @Test func aFullHistoryKeepsUndoAndRedoForUnrelatedEdits() throws {
    try withHistory { history, _ in
        history.limits = HistoryLimits(days: 0, count: 3)
        let oldest = try #require(history.add(.text("First")))
        let second = try #require(history.add(.text("Second")))
        let kept = try #require(history.add(.text("Third")))
        history.change { $0.clips[kept]?.title = "Keep this change" }
        let fourth = try #require(history.add(.text("Fourth")))
        history.undo()
        #expect(history.library.clips[kept]?.title == "" && history.canRedo)
        let fifth = try #require(history.add(.text("Fifth")))
        history.redo()
        #expect(history.library.clips[kept]?.title == "Keep this change" && history.canUndo)
        #expect(history.results.map(\.id) == [fifth, fourth, kept])
        #expect(history.library.clips[oldest] == nil && history.library.clips[second] == nil)
        #expect(try history.store.load() == history.library)
    }
}

@MainActor @Test func savingADraftInAFullLibraryCanBeUndoneWithoutRestoringExpiredItems() throws {
    try withHistory { history, _ in
        history.limits = HistoryLimits(days: 0, count: 1)
        let expired = try #require(history.add(.text("Old copy")))
        let project = Project(name: "Saved", color: 2)
        history.change { $0.projects = [project] }
        history.show(project.id)
        #expect(history.saveNewItem(.text("Reusable draft")))
        let saved = try #require(history.results.first?.id)
        history.undo()
        #expect(history.library.projects == [project] && history.library.clips.isEmpty)
        #expect(throws: AppError.self) { try history.store.payload(expired) }
        history.redo()
        #expect(history.library.projects.first?.members == [saved] && history.library.clips.count == 1)
        #expect(try history.capture(saved).clip.text == "Reusable draft")
        #expect(try history.store.load() == history.library)
    }
}

@MainActor @Test func expirationStopsAtTheAffectedPinAndPreservesLaterEdits() throws {
    try withHistory { history, _ in
        history.limits = HistoryLimits(days: 0, count: 2)
        let pin = try #require(history.add(.text("Pinned")))
        let project = Project(name: "Saved", color: 2, members: [pin])
        history.change { $0.projects = [project] }
        let note = try #require(history.add(.text("Other")))
        history.change { $0.clips[note]?.title = "Note" }
        let recent = try #require(history.add(.text("Recent")))
        history.undo()
        #expect(history.library.clips[note]?.title == "" && !history.canUndo)
        history.undo()
        #expect(history.library.projects == [project] && history.library.clips[pin]?.inHistory == false)
        #expect(history.results.map(\.id) == [recent, note])
        #expect(try history.store.load() == history.library)
    }
}

@MainActor @Test func automaticCleanupCannotRestoreAPinToAnExpiredItem() throws {
    try withHistory { history, _ in
        let project = Project(name: "Saved", color: 2)
        history.change { $0.projects = [project] }
        let old = try #require(history.add(.text("Past")))
        history.change { $0.clips[old]?.date = .distantPast }
        history.change { $0.pin([old], to: project.id) }
        history.change { $0.unpin([old], from: project.id) }
        history.change { $0.projects[0].name = "Renamed" }
        history.prune()
        history.undo()
        history.undo()
        #expect(history.library.projects == [project] && history.library.clips.isEmpty)
        #expect(history.canRedo && !history.canUndo)
        #expect(try history.store.load() == history.library)
    }
}

@MainActor @Test func pastingAPinIntoAFullHistoryPreservesItsRecencyAcrossUndo() throws {
    try withHistory { history, _ in
        let project = Project(name: "Saved", color: 2)
        history.change { $0.projects = [project] }
        history.limits = HistoryLimits(days: 0, count: 1)
        let pin = try #require(history.add(.text("Pin"), to: project.id))
        let other = try #require(history.add(.text("Replace me")))
        history.change { $0.clips[pin]?.title = "Title" }
        #expect(history.write([pin], plain: false) != nil)
        let date = try #require(history.library.clips[pin]?.lastPasted)
        history.undo()
        #expect(history.library.clips[pin]?.title == "" && history.library.clips[pin]?.lastPasted == date)
        #expect(history.results.map(\.id) == [pin] && history.library.clips[other] == nil)
        history.redo()
        #expect(history.library.clips[pin]?.title == "Title" && history.library.clips[pin]?.lastPasted == date)
        #expect(try history.store.load() == history.library)
    }
}

@MainActor @Test func clearOrExpirationNeverRestoresOldClipboardData() throws {
    try withHistory { history, _ in
        let privateItem = try #require(history.add(.text("Remove")))
        history.change { $0.delete([privateItem]) }
        #expect(history.canUndo && history.results.isEmpty)
        history.prune(clear: true)
        history.undo()
        #expect(!history.canUndo && !history.canRedo && history.results.isEmpty)

        let next = try #require(history.add(.text("Second")))
        history.replace(next, with: .text("Edited"))
        history.undo()
        #expect(history.canRedo)
        history.prune(clear: true)
        history.redo()
        #expect(!history.canUndo && !history.canRedo && history.results.isEmpty)

        history.limits.days = 0
        let old = try #require(history.add(.text("Old")))
        history.change { $0.clips[old]?.date = .distantPast }
        history.change { $0.delete([old]) }
        history.limits.days = 1
        history.undo()
        #expect(history.results.isEmpty && !history.canUndo && !history.canRedo)
        #expect(try history.store.load().clips.isEmpty)
        #expect(throws: AppError.self) { try history.store.payload(old) }
    }
}

@MainActor @Test func aReplacedOrRecopiedValueBlocksConflictingUndo() throws {
    try withHistory { history, _ in
        let id = try #require(history.add(.text("First")))
        history.replace(id, with: .text("Second"))
        history.add(.text("Second"))
        history.undo()
        #expect(history.results.map(\.text) == ["Second"])
        history.change { $0.delete([id]) }
        let newer = try #require(history.add(.text("Later")))
        history.change { $0.clips[newer]?.title = "Safe to undo" }
        let fresh = try #require(history.add(.text("Second")))
        #expect(fresh != id)
        history.undo()
        history.undo()
        #expect(history.library.clips[newer]?.title == "")
        #expect(history.results.map(\.id) == [fresh, newer])
        #expect(try history.store.load() == history.library)
    }
}

@MainActor @Test func failedEditKeepsBothUndoAndRedo() throws {
    try withHistory { history, _ in
        let id = try #require(history.add(.text("Saved")))
        history.change { $0.clips[id]?.title = "A" }
        history.change { $0.clips[id]?.title = "B" }
        history.undo()
        let before = history.library
        let missing = Capture.text("No payload").clip
        let saved = history.change {
            $0.delete([id])
            $0.clips[missing.id] = missing
        }
        #expect(!saved && history.library == before && history.canUndo && history.canRedo)
        #expect(try history.store.load() == before)
        history.redo()
        #expect(history.library.clips[id]?.title == "B")
    }
}

@MainActor @Test func undoKeepsTheLastTwentyChanges() throws {
    try withHistory { history, _ in
        let id = try #require(history.add(.text("Sample")))
        for i in 1...23 { history.change { $0.clips[id]?.title = "Title \(i)" } }
        for _ in 1...23 { history.undo() }
        #expect(!history.canUndo && history.library.clips[id]?.title == "Title 3")
        for _ in 1...23 { history.redo() }
        #expect(!history.canRedo && history.library.clips[id]?.title == "Title 23")
    }
}

@MainActor @Test func undoSelectsOnlyTheRestoredItemsInTheCurrentSearch() throws {
    try withHistory { history, _ in
        let first = try #require(history.add(.text("Letter one")))
        let second = try #require(history.add(.text("Other")))
        let third = try #require(history.add(.text("Letter two")))
        history.change { $0.delete([first, second, third]) }
        history.add(.text("Letter three"))
        history.filter.query = "Letter"
        history.undo()
        #expect(history.selected == [third, first] && history.cursor == third)
        #expect(history.filter.query == "Letter" && history.results.count == 3)
        #expect(history.library.clips.count == 4 && !history.canUndoDelete)
    }
}

@MainActor @Test func deleteRangeLeavesTheNextItemReadyToPaste() throws {
    try withHistory { history, _ in
        let last = try #require(history.add(.text("Last")))
        let next = try #require(history.add(.text("Next")))
        let second = try #require(history.add(.text("Second")))
        let first = try #require(history.add(.text("First")))
        history.select(first)
        history.select(second, extend: true)
        history.change { $0.delete(history.selection) }
        #expect(history.selected == [next] && history.results.map(\.id) == [next, last])
        history.undo()
        #expect(history.selected == [first, second])
        history.redo()
        #expect(history.selected == [next])
    }
}

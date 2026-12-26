import AppKit
import Testing
@testable import CopyPaste

@Test func cleanupCombinesCopyTimeTypeAndAppWithoutMatchingNamesAlone() {
    let now = Date(timeIntervalSince1970: 1_000_000)
    let editor = Source(name: "Editor", bundleID: "test.editor")
    let other = Source(name: "Editor", bundleID: "test.other")
    var library = Library()
    func add(_ value: String, _ age: Double, source: Source, kind: Kind = .text) -> UUID {
        var item = sample(value, age: age)
        item.source = source
        item.kind = kind
        return library.record(item)
    }
    let first = add("First", 3600, source: editor)
    let earlier = add("Earlier", 3601, source: editor)
    let oldest = add("Oldest", 86401, source: editor)
    let link = add("Link", 10, source: editor, kind: .link)
    let another = add("Another", 10, source: other)
    library.markPasted([earlier], at: now)
    var filter = CleanupFilter(period: .hour, source: editor, kind: .text)
    #expect(filter.matching(library, through: now) == [first])
    filter.period = .day
    #expect(filter.matching(library, through: now) == [first, earlier])
    filter.kind = nil
    filter.period = .week
    #expect(filter.matching(library, through: now) == [first, earlier, oldest, link])
    filter.source = nil
    #expect(filter.matching(library, through: now) == [first, earlier, oldest, link, another])
}

@MainActor @Test func selectiveClearKeepsPinsAndLaterCopiesAndDoesNotTouchTheClipboard() throws {
    try withHistory { history, board in
        let project = Project(name: "Keep", color: 2)
        history.change { $0.projects = [project] }
        let pinned = try #require(history.add(.text("Pin"), to: project.id))
        let item = try #require(history.add(.text("Remove")))
        let link = try #require(history.add(.text("https://example.com")))
        history.stack.add([item, pinned, link])
        let version = board.changeCount
        let request = HistoryCleanup.clear(CleanupFilter(kind: .text))
        #expect(!history.clean(request) { _ in false })
        #expect(history.library.clips.count == 3 && history.canUndo)
        let applied = history.clean(request) { review in
            #expect(review.ids == [item, pinned] && review.pinned == [pinned] && review.deleteCount == 1)
            history.add(.text("New"))
            return true
        }
        #expect(applied && board.changeCount == version)
        #expect(history.results.map(\.text) == ["New", "https://example.com"])
        #expect(history.stack.ids == [pinned, link])
        #expect(!history.canUndo && !history.canRedo)
        #expect(try history.store.load() == history.library)
        #expect(throws: AppError.self) { try history.store.payload(item) }
        history.show(project.id)
        #expect(history.results.map(\.id) == [pinned])
        #expect(try history.capture(pinned).clip.text == "Pin")
    }
}

@MainActor @Test func clearingLargeItemsOnlyCountsStorageForDeletedCopies() throws {
    try withHistory { history, board in
        let project = Project(name: "Keep", color: 2)
        history.change { $0.projects = [project] }
        let editor = Source(name: "Editor", bundleID: "test.editor")
        let other = Source(name: "Editor", bundleID: "test.other")
        func attachment(_ value: UInt8, from source: Source, bytes: Int = 1_100_000) -> Capture {
            let format = Format(type: "test.binary", data: Data(repeating: value, count: bytes))
            return .describe(Payload(items: [[format]]), source: source)
        }
        let pinned = try #require(history.add(attachment(1, from: editor), to: project.id))
        let large = try #require(history.add(attachment(2, from: editor)))
        let small = try #require(history.add(attachment(3, from: editor, bytes: 100)))
        let unrelated = try #require(history.add(attachment(4, from: other)))
        let sizes = try history.store.itemSizes(atLeast: .oneMB)
        #expect(Set(sizes.keys) == [pinned, large, unrelated])
        #expect(try history.store.itemSizes(atLeast: .fiveMB).isEmpty)
        let filter = CleanupFilter(source: editor, kind: .other, minimumSize: .oneMB)
        let threshold: [UUID: Int64] = [pinned: 999_999, large: 1_000_000]
        #expect(filter.matching(history.library, through: Date(), sizes: threshold) == [large])
        let version = board.changeCount
        let before = history.library
        #expect(!history.clean(.clear(filter)) { _ in false })
        #expect(history.library == before)
        let applied = history.clean(.clear(filter)) { review in
            #expect(review.ids == [large, pinned] && review.pinned == [pinned])
            #expect(review.deletedBytes == sizes[large])
            history.add(attachment(5, from: editor))
            return true
        }
        #expect(applied && board.changeCount == version && !history.canUndo)
        #expect(history.library.clips[pinned]?.inHistory == false && history.library.clips[large] == nil)
        #expect(history.library.projects.first?.members == [pinned])
        #expect(history.results.count == 3 && history.results.suffix(2).map(\.id) == [unrelated, small])
        #expect(try history.store.load() == history.library)
        let remaining = try history.store.itemSizes(atLeast: .oneMB)
        #expect(filter.matching(history.library, through: Date(), sizes: remaining).count == 1)
    }
}

@MainActor @Test func changedReviewCannotRemoveANewCopyWithTheSameID() throws {
    try withHistory { history, _ in
        let item = try #require(history.add(.text("Saved")))
        let applied = history.clean(.clear(CleanupFilter())) { _ in
            history.add(.text("Saved"))
            return true
        }
        #expect(!applied && history.notice != nil && history.results.map(\.id) == [item])
        #expect(try history.store.load() == history.library)
    }
}

@MainActor @Test func historyCountLimitRespectsPasteOrderPinsAndRestart() throws {
    try withHistory { history, board in
        let project = Project(name: "Saved", color: 4)
        history.change { $0.projects = [project] }
        let pin = try #require(history.add(.text("Pin"), to: project.id))
        let a = try #require(history.add(.text("First")))
        let b = try #require(history.add(.text("Second")))
        let proposed = HistoryLimits(days: 0, count: 2)
        #expect(!history.clean(.limits(proposed)) { _ in false })
        #expect(history.limits == HistoryLimits() && history.results.count == 3)
        #expect(history.clean(.limits(proposed)) { $0.pinned == [pin] && $0.deleteCount == 0 })
        #expect(history.results.map(\.id) == [b, a])
        #expect(history.write([a], plain: false) != nil)
        let c = try #require(history.add(.text("Third")))
        #expect(history.results.map(\.id) == [c, a] && history.library.clips[b] == nil)
        #expect(history.write([pin], plain: false) != nil)
        #expect(history.results.map(\.id) == [pin, c] && history.library.clips[a] == nil)
        #expect(history.library.projects.first?.members == [pin])
        let reopened = try History(store: history.store, board: board, defaults: history.defaults)
        #expect(reopened.limits == proposed && reopened.library == history.library)
        #expect(reopened.clean(.limits(HistoryLimits(days: 0))) { _ in false })
        #expect(reopened.defaults.object(forKey: "historyLimit") == nil)
        reopened.add(.text("Fourth"))
        #expect(reopened.results.count == 3)
    }
}

@MainActor @Test func storageTargetCountsSavedBytesAndKeepsPinnedItemsOutsideTheTarget() throws {
    try withHistory { history, board in
        let version = board.changeCount
        let project = Project(name: "Keep", color: 3)
        history.change { $0.projects = [project] }
        let pinned = try #require(history.add(.text(String(repeating: "pin ", count: 3000)), to: project.id))
        let recent = try #require(history.add(.text("Recently pasted")))
        let oldest = try #require(history.add(.text("Least recent")))
        let new = try #require(history.add(.text("New copy")))
        history.markPasted([recent])
        let sizes = try history.store.itemSizes()
        let target = try #require(sizes[recent]) + #require(sizes[new])
        let proposed = HistoryLimits(days: 0, unpinnedBytes: target)
        let before = history.library
        #expect(!history.clean(.limits(proposed)) { _ in false })
        #expect(history.limits == HistoryLimits())
        #expect(history.library == before)
        let approved = history.clean(.limits(proposed)) { review in
            review.ids == [oldest] && review.pinned.isEmpty && review.deletedBytes == sizes[oldest]
        }
        #expect(approved && history.results.map(\.id) == [recent, new, pinned])
        let reopened = try History(store: history.store, board: board, defaults: history.defaults)
        #expect(reopened.limits == proposed && reopened.library == history.library)
        reopened.stack.add([pinned, recent, new])
        let large = try #require(reopened.add(.text(String(repeating: "🍂", count: 4000))))
        #expect(reopened.results.map(\.id) == [large, pinned])
        #expect(reopened.stack.ids == [pinned] && reopened.library.projects[0].members == [pinned])
        #expect(board.changeCount == version && (try? reopened.store.load()) == reopened.library)
        #expect(reopened.clean(.limits(HistoryLimits(days: 0))) { _ in false })
        reopened.add(.text("Keep more"))
        #expect(reopened.results.count == 3)
    }
}

@MainActor @Test func aNewCopyDuringStorageReviewCannotBeClearedWithoutReview() throws {
    try withHistory { history, _ in
        let first = try #require(history.add(.text("First")))
        let second = try #require(history.add(.text("Second")))
        var third: UUID?
        let proposed = HistoryLimits(days: 0, unpinnedBytes: 1)
        let accepted = history.clean(.limits(proposed)) { review in
            #expect(review.ids == [first])
            third = history.add(.text("Arrived during review"))
            return true
        }
        #expect(!accepted && history.limits.unpinnedBytes == nil)
        let latest = try #require(third)
        #expect(history.results.map(\.id) == [latest, second, first])
        #expect(try history.store.load() == history.library)
    }
}

@MainActor @Test func scheduledStorageCleanupAccountsForEditsAndPreservesUnrelatedUndo() throws {
    try withHistory { history, board in
        let project = Project(name: "Pinned", color: 2)
        history.change { $0.projects = [project] }
        let first = try #require(history.add(.text("First")))
        let second = try #require(history.add(.text("Second")))
        let pinned = try #require(history.add(.text("Third"), to: project.id))
        let sizes = try history.store.itemSizes()
        let bytes = try #require(sizes[first]) + #require(sizes[second])
        history.limits = HistoryLimits(days: 0, unpinnedBytes: bytes)
        try #require(history.replace(second, with: .text(String(repeating: "Edited", count: 1000))))
        history.change { $0.clips[pinned]?.title = "Keep this change" }
        let version = board.changeCount
        history.prune()
        #expect(history.results.map(\.id) == [pinned, second])
        #expect(history.canUndo && history.library.clips[first] == nil)
        history.undo()
        #expect(history.library.clips[pinned]?.title == "")
        #expect(history.library.clips[first] == nil && board.changeCount == version)
        #expect(try history.store.load() == history.library)
    }
}

@MainActor @Test func savingADraftCannotDeleteItsSourcesToFitHistoryLimits() throws {
    try withHistory { history, board in
        let version = board.changeCount
        let source = try #require(history.add(.text("Source text")))
        history.draft = try history.makeDraft([source])
        history.draft?.text = "My edited version"
        let before = history.library
        for limits in [HistoryLimits(days: 0, count: 1), HistoryLimits(days: 0, unpinnedBytes: 1)] {
            history.limits = limits
            #expect(!history.saveDraft())
            #expect(history.notice == AppError.wouldRemoveSource.message)
            #expect(history.draft?.text == "My edited version" && history.library == before)
            #expect(try history.store.load() == before)
        }
        history.limits = HistoryLimits(days: 0)
        #expect(history.saveDraft() && history.library.clips[source] != nil)
        #expect(history.results.first?.text == "My edited version" && board.changeCount == version)
    }
}

@MainActor @Test func clearingAnEmptyFilterDoesNotDiscardUnrelatedUndo() throws {
    try withHistory { history, _ in
        let id = try #require(history.add(.text("Keep")))
        history.change { $0.clips[id]?.title = "Title" }
        history.clean(.clear(CleanupFilter(kind: .image))) { _ in true }
        history.undo()
        #expect(history.library.clips[id]?.title == "")
    }
}

@MainActor @Test func clearAllAlsoRemovesCopiesMadeBeforeAClockCorrection() throws {
    try withHistory { history, _ in
        let id = try #require(history.add(.text("Before the clock changed")))
        history.change { $0.clips[id]?.date = .distantFuture }
        history.prune(clear: true)
        #expect(history.library.clips.isEmpty && !history.canUndo)
        #expect(try history.store.load().clips.isEmpty)
    }
}

@MainActor @Test func reclaimingSpacePreservesUndoTheStackAndAPauseDeadline() async throws {
    try await withAsyncHistory { history in
        let note = try #require(history.add(.text("Keep")))
        let original = Capture.text(String(repeating: "Large sample ", count: 15_000))
        let removed = try #require(history.add(original))
        history.change { $0.delete([removed]) }
        history.stack.add([note])
        history.pause(for: .fifteenMinutes)
        let until = history.resumeAt
        let version = history.board.changeCount
        let before = try history.store.usage()
        try #require(before.reusableBytes > 0)
        let after = try await history.reclaimSpace()
        #expect(after.fileBytes < before.fileBytes && history.spaceRecovery == nil)
        #expect(history.paused && history.resumeAt == until && history.board.changeCount == version)
        #expect(history.stack.ids == [note] && history.canUndoDelete)
        history.undo()
        let restored = try history.capture(removed)
        #expect(restored.payload.fingerprint == original.clip.fingerprint)
        #expect(try history.store.load() == history.library)
    }
}

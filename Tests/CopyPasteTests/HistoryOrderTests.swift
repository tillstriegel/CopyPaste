import AppKit
import Testing
@testable import CopyPaste

@MainActor @Test func oneCaptureCanExpireBothPinnedAndUnpinnedItems() throws {
    try withHistory { history, _ in
        let project = Project(name: "Keep", color: 2)
        history.change { $0.projects = [project] }
        history.limits.days = 0
        func old(_ value: String) -> Capture {
            let capture = Capture.text(value)
            var clip = capture.clip
            clip.date = Date().addingTimeInterval(-172_800)
            return Capture(clip: clip, payload: capture.payload)
        }
        let pinned = try #require(history.add(old("Pinned"), to: project.id))
        let unpinned = try #require(history.add(old("Expired")))
        history.stack.add([pinned, unpinned])
        history.limits.days = 1
        let new = try #require(history.add(.text("New")))
        #expect(history.results.map(\.id) == [new])
        #expect(history.stack.ids == [pinned])
        let saved = try history.store.load()
        #expect(saved == history.library)
        #expect(saved.clips[pinned]?.inHistory == false)
        #expect(saved.clips[unpinned] == nil)
        #expect(throws: AppError.self) { try history.store.payload(unpinned) }
        history.filter.query = "pinned"
        #expect(history.results.map(\.id) == [pinned])
        #expect(history.write([pinned], plain: false) != nil)
        history.show(nil)
        #expect(history.results.map(\.id) == [pinned, new])
        #expect(try history.store.load() == history.library)
    }
}

@MainActor @Test func incrementalHistoryAgreesWithReloadAcrossEditsAndSearches() throws {
    try withHistory { history, _ in
        let project = Project(name: "Samples", color: 7)
        history.change { $0.projects = [project] }
        let now = Date()
        for i in 0..<90 {
            let capture = Capture.text("Example \(i % 31)")
            var clip = capture.clip
            clip.date = now.addingTimeInterval(-Double(i % 13))
            let id = try #require(history.add(Capture(clip: clip, payload: capture.payload),
                                              to: i.isMultiple(of: 5) ? project.id : nil))
            if i.isMultiple(of: 4), let other = history.results.last {
                #expect(history.write([id, other.id, id], plain: true) != nil)
            }
            if i.isMultiple(of: 7) { history.filter.query = "example 1" }
            if i.isMultiple(of: 8) { history.show(project.id) }
            if i.isMultiple(of: 9) { history.show(nil) }
            if i.isMultiple(of: 11) { history.change { $0.clips[id]?.title = "Title \(i)" } }
            if i.isMultiple(of: 13) { history.change { $0.delete([id]) }; history.undo() }
            let saved = try history.store.load()
            #expect(saved == history.library)
            let reloaded = saved.results(project: history.project, filter: history.filter)
            #expect(history.results.map(\.id) == reloaded.map(\.id))
            #expect(history.results.map(\.title) == reloaded.map(\.title))
        }
        history.show(nil)
        let reopened = try History(store: history.store, board: history.board, defaults: history.defaults)
        #expect(reopened.results == history.results)
        #expect(history.results.count == 31)
    }
}

@MainActor @Test func extendSelectionAfterItsAnchorIsDeleted() throws {
    try withHistory { history, _ in
        let last = try #require(history.add(.text("Third")))
        let middle = try #require(history.add(.text("Second")))
        let first = try #require(history.add(.text("First")))
        history.select(first)
        history.select(middle, extend: true)
        history.change { $0.delete([first]) }
        #expect(history.selected == [middle])
        history.move(1, extend: true)
        #expect(history.selected == [middle, last])
    }
}

@MainActor @Test func liveSearchAgreesWithAFullSearchAfterEachChange() async throws {
    try await withAsyncHistory { history in
        let large = String(repeating: "Garden notes. ", count: 160_000)
        let chapter = try #require(history.add(.text(large)))
        let label = try #require(history.add(.text("Planting guide")))
        let photo = try #require(history.add(.text("Garden photographs")))
        let project = Project(name: "Book", color: 2, members: [label, chapter])
        history.change { $0.projects = [project] }
        @MainActor func checkResults() {
            let full = history.library.results(project: history.project, filter: history.filter)
            #expect(history.results.map(\.id) == full.map(\.id))
            #expect(history.results.map(\.title) == full.map(\.title))
            #expect(history.results.map(\.lastPasted) == full.map(\.lastPasted))
        }
        history.filter.query = "garden"
        try await waitForSearch(history)
        history.markPasted([chapter])
        checkResults()
        history.change { $0.clips[label]?.title = "Garden guide" }
        checkResults()
        let entry = try #require(history.add(.text("New garden entry")))
        checkResults()
        history.replace(photo, with: .text("Portraits"))
        checkResults()
        history.undo()
        checkResults()
        history.filter.pinnedOnly = true
        try await waitForSearch(history)
        history.markPasted([entry, label])
        checkResults()
        history.change { $0.pin([photo], to: project.id) }
        checkResults()
        history.show(project.id)
        history.filter.query = "garden"
        try await waitForSearch(history)
        history.markPasted([photo, chapter, entry])
        checkResults()
        history.change { $0.removeProject(project.id) }
        checkResults()
        #expect(history.project == nil && history.results.count == 4)
        history.change { $0.delete([entry]) }
        checkResults()
    }
}

@MainActor @Test func recopyAfterAnEditUsesTheMostRecentMatchingClip() throws {
    try withHistory { history, board in
        let earlier = try #require(history.add(.text("First version")))
        let later = try #require(history.add(.text("Updated version")))
        let project = Project(name: "Saved", color: 2, members: [later, earlier])
        history.change { library in
            library.projects = [project]
            library.clips[earlier]?.title = "First note"
            library.clips[later]?.title = "Second note"
        }
        #expect(history.replace(earlier, with: .text("Updated version")))
        for id in [earlier, later, earlier] {
            #expect(history.write([id], plain: false) != nil)
            #expect(history.results.first?.id == id)
            let recorded = history.add(.text("Updated version"))
            #expect(recorded == id)
            #expect(history.results.first?.id == id)
            #expect(history.library.clips[earlier]?.title == "First note")
            #expect(history.library.clips[later]?.title == "Second note")
            #expect(history.library.projects == [project])
        }
        let reopened = try History(store: history.store, board: board, defaults: history.defaults)
        #expect(reopened.add(.text("Updated version")) == earlier)
        #expect(reopened.library.clips.count == 2)
    }
}

@MainActor @Test func pasteSpecialFollowsTheWholeSelectionAsItemsAndFiltersChange() async throws {
    try await withAsyncHistory { history in
        let last = try #require(history.add(.text("Third entry")))
        let middle = try #require(history.add(try pdfCapture(["Second entry"])))
        let first = try #require(history.add(.text("First entry")))
        history.selectAll()
        #expect(history.selected == [first, middle, last] && !history.canUsePasteSpecial)
        history.select(middle, toggle: true)
        #expect(history.selected == [first, last] && history.canUsePasteSpecial)
        history.move(2, extend: true)
        #expect(history.selected == [first, middle, last] && !history.canUsePasteSpecial)
        history.indexPDFs = true
        await history.recognize(middle, extract: false)
        #expect(history.canUsePasteSpecial)
        #expect(try history.makeDraft(history.selected).text == "First entry\nSecond entry\nThird entry")
        #expect(history.clearIndex { $0 == 1 })
        #expect(!history.canUsePasteSpecial)
        history.filter.kind = .text
        history.selectAll()
        #expect(history.selected == [first, last] && history.canUsePasteSpecial)
        history.change { $0.delete([first, last]) }
        #expect(history.selected.isEmpty && !history.canUsePasteSpecial)
        history.undo()
        #expect(history.selected == [first, last] && history.canUsePasteSpecial)
    }
}

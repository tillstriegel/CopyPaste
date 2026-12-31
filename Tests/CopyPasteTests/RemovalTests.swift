import AppKit
import Testing
@testable import CopyPaste

@MainActor @Test func removingAMixedSelectionFromHistoryKeepsEveryPinAndSupportsUndo() throws {
    try withHistory { history, board in
        let kept = try #require(history.add(.text("Pin this")))
        let temporary = try #require(history.add(.text("One use")))
        let other = try #require(history.add(.text("Another pin")))
        let projects = [Project(name: "Replies", color: 2, members: [kept, other]),
                        Project(name: "Work", color: 3, members: [other, kept])]
        history.change { $0.projects = projects }
        let original = history.library
        let version = board.changeCount
        history.remove([kept, temporary]) { review, canRemoveFromHistory in
            #expect(canRemoveFromHistory && review.pinned == [kept] && review.deleteCount == 1)
            return .history
        }
        #expect(history.results.map(\.id) == [other])
        #expect(history.library.projects == projects && history.library.clips[temporary] == nil)
        #expect(try history.capture(kept).clip.text == "Pin this")
        #expect(try history.store.load() == history.library)
        history.undo()
        #expect(history.library == original && history.selected == [temporary, kept])
        history.redo()
        #expect(history.results.map(\.id) == [other] && history.library.projects == projects)
        #expect(board.changeCount == version)
    }
}

@MainActor @Test func projectOnlySearchResultsNeedAnExplicitDeleteEverywhere() throws {
    try withHistory { history, _ in
        let id = try #require(history.add(.text("Saved reply")))
        let project = Project(name: "Mail", color: 3, members: [id])
        history.change {
            $0.projects = [project]
            $0.removeFromHistory([id])
        }
        let original = history.library
        history.filter.query = "reply"
        #expect(history.selected == [id])
        history.remove([id]) { review, canRemoveFromHistory in
            #expect(!canRemoveFromHistory && review.pinned == [id])
            return nil
        }
        #expect(history.library == original && history.selected == [id])
        history.remove([id]) { _, _ in .everywhere }
        #expect(history.results.isEmpty && history.library.clips.isEmpty)
        #expect(history.library.projects.first?.members.isEmpty == true)
        history.undo()
        #expect(history.library == original && history.selected == [id])
        #expect(try history.store.load() == original)
    }
}

@MainActor @Test func aCopyDuringRemovalCannotBeDeletedByAnOldDecision() throws {
    try withHistory { history, _ in
        let id = try #require(history.add(.text("Saved reply")))
        let project = Project(name: "Mail", color: 3, members: [id])
        history.change { $0.projects = [project] }
        history.remove([id]) { _, _ in
            history.add(.text("Saved reply"))
            return .everywhere
        }
        #expect(history.library.clips[id] != nil && history.notice != nil)
        history.remove([id]) { _, _ in
            history.add(.text("New copy"))
            return .everywhere
        }
        #expect(history.results.map(\.text) == ["New copy"])
        #expect(try history.store.load() == history.library)
    }
}

@MainActor @Test func unpinnedDeletionAndRemovingOnePinNeedNoExtraDecision() throws {
    try withHistory { history, _ in
        let id = try #require(history.add(.text("Letter")))
        let project = Project(name: "Letters", color: 2, members: [id])
        history.change { $0.projects = [project] }
        history.show(project.id)
        history.remove([id]) { _, _ in Issue.record("Removing one pin is not a global deletion"); return nil }
        #expect(history.results.isEmpty && history.library.clips[id]?.inHistory == true)
        history.show(nil)
        history.remove([id]) { _, _ in Issue.record("Deleting an unpinned clip should be immediate"); return nil }
        #expect(history.library.clips.isEmpty)
    }
}

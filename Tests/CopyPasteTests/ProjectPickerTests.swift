import AppKit
import Testing
@testable import CopyPaste

@MainActor @Test func findProjectsByNameWithoutChangingTheShelf() throws {
    try withHistory { history, _ in
        let id = try #require(history.add(.text("Keep this selection")))
        var projects = (0..<200).map { Project(name: "Project \($0)", color: $0 % 8) }
        projects += [Project(name: "Café Press", color: 2), Project(name: "Press Office Café", color: 4)]
        history.change { $0.projects = projects }
        history.filter.query = "keep"
        let picker = ProjectPicker(mode: .open, selection: history.selected, current: projects[180].id)
        #expect(picker.destination(in: projects)?.id == projects[180].id)
        picker.query = "press cafe"
        #expect(picker.matches(projects).map(\.name) == ["Café Press", "Press Office Café"])
        picker.move(1, in: projects)
        #expect(picker.destination(in: projects)?.id == projects.last?.id)
        picker.query = "\"café press\""
        #expect(picker.destination(in: projects)?.name == "Café Press")
        picker.query = "Missing"
        picker.move(-1, in: projects)
        #expect(picker.destination(in: projects) == nil)
        #expect(history.selected == [id] && history.filter.query == "keep" && history.project == nil)
    }
}

@MainActor @Test func pinMissingItemsKeepsExistingProjectOrderAndUndoesAsOneChange() throws {
    try withHistory { history, _ in
        let ids = try ["One", "Two", "Three", "Four"].map { value in
            try #require(history.add(.text(value)))
        }
        let project = Project(name: "Saved", color: 1, members: [ids[1], ids[0]])
        let picker = ProjectPicker(mode: .pin, selection: [ids[3], ids[1], ids[2]], current: nil)
        #expect(picker.savedCount(in: project) == 1)
        history.change { $0.projects = [project] }
        history.change { try $0.addToProject([ids[3], ids[1], ids[2], ids[3]], to: project.id) }
        #expect(history.library.projects.first?.members == [ids[1], ids[0], ids[3], ids[2]])
        #expect(picker.alreadySaved(in: history.library.projects[0]))
        #expect(try history.store.load() == history.library)
        history.change { try $0.addToProject([ids[3]], to: project.id) }
        history.undo()
        #expect(history.library.projects == [project])
    }
}

@MainActor @Test func projectPickerClosesWhenASelectedItemExpires() throws {
    try withHistory { history, _ in
        let first = try #require(history.add(.text("Keep")))
        let second = try #require(history.add(.text("Expire")))
        let project = Project(name: "Saved", color: 3, members: [first])
        history.change { $0.projects = [project] }
        history.projectPicker = ProjectPicker(mode: .pin, selection: [first, second], current: nil)
        history.prune(clear: true)
        #expect(history.projectPicker == nil && history.library.clips[second] == nil)
        #expect(history.library.projects == [project])
    }
}

@MainActor @Test func movingProjectItemsPreservesPositionsOtherPinsAndTheLastReference() throws {
    try withHistory { history, board in
        let version = board.changeCount
        let ids = try (1...5).map { number in try #require(history.add(.text("Proof \(number)"))) }
        let source = Project(name: "Review", color: 2, members: Array(ids.prefix(4)))
        let target = Project(name: "Ready", color: 4, members: [ids[4], ids[1]])
        let shared = Project(name: "Shared", color: 1, members: [ids[2]])
        history.change {
            $0.projects = [source, target, shared]
            $0.removeFromHistory([ids[0]])
        }
        let before = history.library
        let picker = ProjectPicker(mode: .move, selection: [ids[2], ids[1], ids[0]], current: source.id)
        #expect(history.change { try picker.save(to: target.id, in: &$0) })
        let moved = history.library
        #expect(moved.projects[0].members == [ids[3]])
        #expect(moved.projects[1].members == [ids[4], ids[1], ids[2], ids[0]])
        #expect(moved.projects[2] == shared && moved.clips == before.clips)
        #expect(try history.capture(ids[0]).clip.text == "Proof 1")
        #expect(try history.store.load() == moved)
        history.undo()
        #expect(history.library == before)
        history.redo()
        #expect(history.library == moved && board.changeCount == version)
    }
}

@MainActor @Test func moveOutOfHistoryStaysSearchableAndDoesNotDeleteOtherProjectCopies() throws {
    try withHistory { history, board in
        let first = try #require(history.add(.text("Letter to edit")))
        let next = try #require(history.add(.text("Letter to print")))
        let project = Project(name: "Letters", color: 3, members: [first])
        history.change { $0.projects = [project] }
        let before = history.library
        let picker = ProjectPicker(mode: .move, selection: [next, first], current: nil)
        #expect(history.change { try picker.save(to: project.id, in: &$0) })
        #expect(history.results.isEmpty && history.library.projects[0].members == [first, next])
        history.filter.query = "Letter"
        #expect(Set(history.results.map(\.id)) == [first, next])
        history.undo()
        #expect(history.library == before)
        history.redo()
        history.filter = Filter()
        #expect(history.results.isEmpty)
        history.markPasted([first])
        #expect(history.results.map(\.id) == [first])
        history.undo()
        #expect(history.library.projects == [project] && history.library.clips[first]?.lastPasted != nil)
        #expect(try history.store.load() == history.library)
        #expect(board.string(forType: .string) == "before launch")
    }
}

@MainActor @Test func rejectedMovesLeaveBothProjectsAndUndoIntact() throws {
    try withHistory { history, _ in
        let a = try #require(history.add(.text("Not in source")))
        let b = try #require(history.add(.text("Only in source")))
        let source = Project(name: "Posts", color: 0, members: [b])
        let target = Project(name: "Sent", color: 1)
        history.change {
            $0.projects = [source, target]
            $0.removeFromHistory([b])
        }
        let before = history.library
        for (from, to) in [(source.id, source.id), (source.id, target.id), (source.id, UUID()), (UUID(), target.id)] {
            #expect(!history.change { try $0.moveToProject([a, b], from: from, to: to) })
            #expect(history.library == before)
        }
        #expect(!history.change {
            let project = Project(name: "New", color: 0)
            $0.projects.append(project)
            try $0.moveToProject([a, b], from: nil, to: project.id)
        })
        #expect(history.library == before && history.notice != nil)
        #expect(try history.store.load() == before)
        history.undo()
        #expect(history.library.projects.isEmpty && history.library.clips[b]?.inHistory == true)
    }
}

@MainActor @Test func pinningWithAStaleSelectionDoesNotPartiallyUpdateTheProject() throws {
    try withHistory { history, _ in
        let kept = try #require(history.add(.text("Selected")))
        let lost = try #require(history.add(.text("Also selected")))
        let project = Project(name: "Replies", color: 2)
        history.change { $0.projects = [project] }
        let picker = ProjectPicker(mode: .pin, selection: [kept, lost], current: nil)
        history.change { $0.delete([lost]) }
        let before = history.library
        #expect(!history.change { try picker.save(to: project.id, in: &$0) })
        #expect(history.library == before && history.notice != nil)
        history.undo()
        #expect(history.library.clips[lost] != nil)
        #expect(!history.change { try picker.save(to: UUID(), in: &$0) })
        #expect(history.library.projects == [project])
    }
}

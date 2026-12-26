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
        history.change { $0.addToProject([ids[3], ids[1], ids[2], ids[3]], to: project.id) }
        #expect(history.library.projects.first?.members == [ids[1], ids[0], ids[3], ids[2]])
        #expect(picker.alreadySaved(in: history.library.projects[0]))
        #expect(try history.store.load() == history.library)
        history.change { $0.addToProject([ids[3]], to: project.id) }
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

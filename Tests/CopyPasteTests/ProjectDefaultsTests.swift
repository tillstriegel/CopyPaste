import Foundation
import Testing
@testable import CopyPaste

@MainActor @Test func projectsCanOpenFirstInSeveralAppsWithoutChangingClipboardOrCaptures() throws {
    try withHistory { history, board in
        let text = try #require(history.add(.text("Ready on Friday")))
        let project = Project(name: "Replies", color: 2, members: [text])
        let other = Project(name: "Notes", color: 0, members: [text])
        history.change { $0.projects = [project, other] }
        let mail = Source(name: "Mail", bundleID: "test.mail")
        let sameApp = Source(name: "Courrier", bundleID: "TEST.Mail")
        let otherMail = Source(name: "Mail", bundleID: "test.other")
        let version = board.changeCount
        let clips = history.library.clips
        #expect(history.openingProject(for: mail) == nil)
        history.setOpeningProject(project.id, for: mail)
        #expect(history.openingProject(for: otherMail) == nil)
        history.setOpeningProject(project.id, for: otherMail)
        #expect(history.openingProject(for: sameApp) == project.id)
        history.setOpeningProject(other.id, for: sameApp)
        #expect(history.openingProject(for: mail) == other.id)
        #expect(history.openingProject(for: otherMail) == project.id)
        #expect(try history.store.load() == history.library)
        history.undo()
        #expect(history.openingProject(for: mail) == project.id)
        history.redo()
        history.change { $0.projects.reverse(); $0.projects[0].name = "Current" }
        #expect(history.openingProject(for: mail) == other.id)
        history.change { $0.removeProject(other.id) }
        #expect(history.openingProject(for: mail) == nil)
        history.undo()
        #expect(history.openingProject(for: mail) == other.id)
        history.setOpeningProject(nil, for: mail)
        #expect(history.openingProject(for: sameApp) == nil)
        #expect(history.openingProject(for: otherMail) == project.id)
        #expect(history.library.clips == clips && board.changeCount == version)
    }
}

@MainActor @Test func ignoreUnavailableProjectsAndAppsWhenOpeningTheShelf() throws {
    try withHistory { history, _ in
        let project = Project(name: "Work", color: 4)
        history.change { $0.projects = [project] }
        let editor = Source(name: "Editor", bundleID: "test.editor")
        history.setOpeningProject(project.id, for: editor)
        #expect(history.openingProject(for: editor) == nil)
        history.add(.text("First item"), to: project.id)
        #expect(history.openingProject(for: editor) == project.id)
        let before = history.library
        history.setOpeningProject(UUID(), for: editor)
        #expect(history.library == before)
        history.excluded = ["Test.Editor", "test.chat"]
        #expect(history.openingProject(for: editor) == nil)
        for id in ["", " ", "test.chat", "com.apple.Passwords", Source.local.bundleID] {
            let app = Source(name: "App", bundleID: id)
            history.setOpeningProject(project.id, for: app)
            #expect(history.openingProject(for: app) == nil)
            #expect(history.library == before)
        }
        // An app can still be removed from a project after it has been ignored.
        history.setOpeningProject(nil, for: editor)
        history.excluded = []
        #expect(history.openingProject(for: editor) == nil)
    }
}

@Test func existingProjectsDecodeWithoutAnOpeningApp() throws {
    let id = UUID()
    let archive: [String: Any] = ["id": id.uuidString, "name": "Invitations", "color": 0, "members": []]
    let data = try PropertyListSerialization.data(fromPropertyList: archive, format: .binary, options: 0)
    let project = try PropertyListDecoder().decode(Project.self, from: data)
    #expect(project.id == id && project.openingApps == nil)
}

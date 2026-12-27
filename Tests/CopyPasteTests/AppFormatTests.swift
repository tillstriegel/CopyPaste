import AppKit
import Testing
@testable import CopyPaste

@MainActor @Test func textFormatUsesTheDestinationAcrossRestarts() throws {
    try withHistory { history, board in
        let rich = Source(name: "Notes", bundleID: "test.rich")
        let plain = Source(name: "Notes", bundleID: "test.plain")
        let other = Source(name: "Other", bundleID: "test.other")
        let version = board.changeCount
        history.setPasteFormat(.original, for: rich)
        history.setPasteFormat(.plain, for: plain)
        #expect(!history.usesPlainText(in: rich))
        #expect(history.usesPlainText(in: plain))
        #expect(!history.usesPlainText(in: other))
        history.plainByDefault = true
        let reloaded = try History(store: history.store, board: board, defaults: history.defaults)
        #expect(!reloaded.usesPlainText(in: rich))
        #expect(reloaded.usesPlainText(in: other))
        let renamed = Source(name: "New name", bundleID: "TEST.RICH")
        #expect(!reloaded.usesPlainText(in: renamed))
        reloaded.setPasteFormat(.automatic, for: renamed)
        #expect(reloaded.usesPlainText(in: rich))
        #expect(reloaded.appFormats.map(\.app) == [plain])
        reloaded.setPasteFormat(.automatic, for: plain)
        let reset = try History(store: history.store, board: board, defaults: history.defaults)
        #expect(reset.appFormats.isEmpty)
        #expect(reset.plainByDefault && board.changeCount == version && !reset.canUndo)
    }
}

@MainActor @Test func textFormatDoesNotSaveUnknownOrIgnoredApps() throws {
    try withHistory { history, _ in
        let editor = Source(name: "Editor", bundleID: "test.editor")
        history.setPasteFormat(.plain, for: editor)
        history.excluded = ["TEST.EDITOR"]
        #expect(!history.usesPlainText(in: editor))
        history.setPasteFormat(.automatic, for: editor)
        for app in [Source.local, editor, Source(name: "Unknown", bundleID: ""),
                    Source(name: "Passwords", bundleID: "com.apple.Passwords")] {
            history.setPasteFormat(.plain, for: app)
        }
        #expect(history.appFormats.isEmpty)
        history.excluded = []
        #expect(!history.usesPlainText(in: editor))
    }
}

@MainActor @Test func stackUsesTheFormatForEachNewDestination() throws {
    try withHistory { history, board in
        let editor = Source(name: "Editor", bundleID: "test.editor")
        let mail = Source(name: "Mail", bundleID: "test.mail")
        history.setPasteFormat(.plain, for: editor)
        history.setPasteFormat(.original, for: mail)
        let text = NSAttributedString(string: "Three tickets", attributes: [.font: NSFont.boldSystemFont(ofSize: 15)])
        let source = try Capture.editedText(text, rich: true)
        let id = try #require(history.add(source))
        history.stack.add([id, id, id])
        let first = try #require(history.stack.entries.first)
        #expect(history.takeFromStack(first.id, destination: editor))
        #expect(board.data(forType: .rtf) == nil && board.string(forType: .string) == text.string)
        history.plainByDefault = true
        #expect(history.takeFromStack(nil, destination: mail) { true })
        #expect(board.data(forType: .rtf) != nil && board.string(forType: .string) == "Three tickets\nThree tickets")
        #expect(try history.capture(id).payload == source.payload)
    }
}

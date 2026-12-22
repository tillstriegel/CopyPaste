import AppKit
import Testing
@testable import CopyPaste

@MainActor
func withHistory(_ run: (History, NSPasteboard) throws -> Void) throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let board = NSPasteboard.withUniqueName()
    let defaults = try #require(UserDefaults(suiteName: url.lastPathComponent))
    defer {
        board.releaseGlobally()
        defaults.removePersistentDomain(forName: url.lastPathComponent)
        try? FileManager.default.removeItem(at: url)
    }
    board.setString("before launch", forType: .string)
    let history = try History(store: Store(directory: url), board: board, defaults: defaults)
    try run(history, board)
}

@MainActor @Test func monitorAndPaste() throws {
    try withHistory { history, board in
        history.poll(source: .local)
        #expect(history.results.isEmpty)
        for value in ["first", "second", "third"] {
            board.clearContents()
            board.setString(value, forType: .string)
            history.poll(source: .local)
        }
        history.show(nil)
        #expect(history.results.map(\.text) == ["third", "second", "first"])
        history.move(2, extend: true)
        #expect(history.selected.count == 3)
        history.move(-1, extend: true)
        #expect(history.selected.count == 2)
        #expect(history.write(history.selected, plain: false))
        history.poll(source: .local)
        #expect(board.string(forType: .string) == "third\nsecond")
        #expect(history.results.count == 3)
        history.paused = true
        board.clearContents()
        board.setString("skip", forType: .string)
        history.paused = false
        history.poll(source: .local)
        #expect(history.results.count == 3)
    }
}

@MainActor @Test func undoAndClear() throws {
    try withHistory { history, _ in
        let id = try #require(history.add(.text("old")))
        history.replace(id, with: .text("new"))
        history.undo()
        #expect(try history.capture(id).clip.text == "old")
        history.change { $0.delete([id]) }
        #expect(history.results.isEmpty)
        history.undo()
        #expect(try history.capture(id).payload == Capture.text("old").payload)
        history.prune(clear: true)
        history.undo()
        #expect(history.results.isEmpty)
    }
}

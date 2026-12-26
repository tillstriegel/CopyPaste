import AppKit
import Testing
@testable import CopyPaste

@MainActor @Test func stackDropRespectsPrivacyAndKeepsFileGroupsOffTheClipboard() throws {
    try withHistory { history, board in
        let drag = NSPasteboard.withUniqueName()
        defer { drag.releaseGlobally() }
        let original = board.changeCount
        let urls = ["Letter.txt", "Postcard.pdf"].map { URL(fileURLWithPath: "/tmp/\($0)") }
        #expect(drag.writeObjects(urls as [NSURL]))
        #expect(!history.addDropToStack(drag, source: .local))
        history.stack.start()
        history.paused = true
        #expect(!history.addDropToStack(drag, source: .local))
        history.paused = false
        history.excluded = ["org.example.ignored"]
        #expect(!history.addDropToStack(drag, source: Source(name: "Ignored", bundleID: "org.example.ignored")))
        history.stack.pause()
        #expect(!history.addDropToStack(drag, source: .local))
        #expect(history.results.isEmpty && history.stack.entries.isEmpty)
        history.stack.start()
        #expect(history.addDropToStack(drag, source: .local))
        let id = try #require(history.stack.ids.first)
        #expect(try history.capture(id).payload.fileURLs == urls)
        #expect(board.changeCount == original)
        drag.clearContents()
        let items = [Capture.text("Public"), Capture.text("Private")].flatMap { $0.payload.pasteboardItems }
        items.last?.setData(Data(), forType: .init("org.nspasteboard.ConcealedType"))
        #expect(drag.writeObjects(items))
        #expect(!history.addDropToStack(drag, source: .local))
        #expect(history.stack.ids == [id] && history.results.count == 1)
        #expect(history.write([id], plain: false, copyOnly: true) != nil)
        #expect(history.stack.state == .paused && history.stack.ids == [id])
    }
}

@Test func queueEditsKeepNewCopiesAndRespectDeletion() {
    let a = UUID(), b = UUID(), c = UUID()
    var stack = PasteStack()
    stack.add([a, b, a])
    let last = stack.entries[2].id
    stack.move(last, by: -1)
    #expect(stack.ids == [a, a, b])
    stack.undo()
    #expect(stack.ids == [a, b, a])
    stack.remove(last)
    stack.add([c])
    stack.undo()
    #expect(stack.ids == [a, b, a, c])
    stack.reverse()
    stack.forget([a])
    #expect(stack.ids == [c, b])
    stack.undo()
    #expect(stack.ids == [b, c])
    stack.remove(last)
    #expect(!stack.canUndo)
    stack.remove(stack.entries[0].id)
    stack.forget([b])
    #expect(!stack.canUndo)
    stack.end()
    stack.undo()
    #expect(stack.entries.isEmpty && stack.state == .closed)
}

@MainActor @Test func stackPausesAfterFailedDeliveryAndSkipsOrdinaryCopies() throws {
    try withHistory { history, board in
        let a = try #require(history.add(.text("First")))
        let b = try #require(history.add(.text("Second")))
        history.stack.add([a, b, a])
        let last = try #require(history.stack.entries.last?.id)
        #expect(!history.takeFromStack(last) { false })
        #expect(history.stack.state == .paused && history.stack.ids == [a, b, a])
        #expect(history.results.first?.id == b)
        #expect(board.string(forType: .string) == "First")
        board.clearContents()
        board.setString("Extra", forType: .string)
        history.poll(source: .local)
        #expect(history.results.first?.text == "Extra")
        #expect(!history.takeFromStack(nil))
        #expect(board.string(forType: .string) == "Extra")
        history.stack.start()
        #expect(history.takeFromStack(last) { true })
        #expect(history.results.first?.id == a)
        #expect(history.stack.ids == [a, b])
        #expect(!history.takeFromStack(last))
        #expect(history.takeFromStack(nil))
        #expect(board.string(forType: .string) == "First\nSecond")
        #expect(history.stack.state == .closed)
        #expect(history.results.first?.id == a)
    }
}

@MainActor @Test func deletingAClipRemovesAllQueuedOccurrencesIncludingUndo() throws {
    try withHistory { history, _ in
        let a = try #require(history.add(.text("First")))
        let b = try #require(history.add(.text("Second")))
        history.stack.add([a, b, a])
        history.stack.remove(history.stack.entries[0].id)
        history.change { $0.delete([a]) }
        history.stack.undo()
        #expect(history.stack.ids == [b])
        history.prune(clear: true)
        history.stack.undo()
        #expect(history.stack.entries.isEmpty)
    }
}

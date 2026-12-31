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

@Test func undoingAShelfAdditionPreservesDuplicatesAndSubsequentCopies() {
    let first = UUID(), second = UUID(), later = UUID()
    var stack = PasteStack()
    stack.add([first])
    stack.add([second, first], undoable: true)
    stack.add([later])
    #expect(stack.ids == [first, second, first, later])
    stack.undo()
    #expect(stack.ids == [first, later])
    #expect(!stack.canUndo)
    stack.pause()
    stack.add([second], undoable: true)
    #expect(stack.state == .paused && stack.canUndo)
    stack.forget([second])
    #expect(stack.ids == [first, later] && !stack.canUndo)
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

@MainActor @Test func stackPasteSavesAPendingCopyWithoutAddingItToTheRequestedFields() throws {
    try withHistory { history, board in
        let id = try #require(history.add(.text("First")))
        history.stack.add([id, id])
        board.clearContents()
        try #require(board.setString("Just copied", forType: .string))
        #expect(history.takeFromStack(nil))
        #expect(board.string(forType: .string) == "First\nFirst")
        history.poll()
        let later = try #require(history.stack.entries.first)
        #expect(history.stack.entries.count == 1)
        #expect(try history.capture(later.clipID).clip.text == "Just copied")
        #expect(history.takeFromStack(later.id))
        #expect(board.string(forType: .string) == "Just copied")
        #expect(history.stack.state == .closed)
    }
}

@MainActor @Test func splittingFromTheShelfStartsAfterAnyPendingCopy() throws {
    try withHistory { history, board in
        let id = try #require(history.add(.text("Street\tCity")))
        board.clearContents()
        try #require(board.setString("Before splitting", forType: .string))
        let version = board.changeCount
        try #require(history.splitIntoStack(id, by: .cells))
        history.poll()
        #expect(history.results.first?.text == "Before splitting")
        #expect(history.stack.entries.map(\.fragment) == ["Street", "City"])
        #expect(board.changeCount == version)
    }
}

@MainActor @Test func aPendingCopyCanExpireTheRowBeforeItIsSplit() throws {
    try withHistory { history, board in
        history.limits.count = 1
        let id = try #require(history.add(.text("Street\tCity")))
        board.clearContents()
        try #require(board.setString("New row", forType: .string))
        #expect(!history.splitIntoStack(id, by: .cells))
        #expect(history.stack.state == .closed && history.stack.entries.isEmpty)
        #expect(history.library.clips[id] == nil)
        #expect(history.notice != nil && board.string(forType: .string) == "New row")
    }
}

@MainActor @Test func aHistoryLimitCannotSilentlyShiftTheNextField() throws {
    try withHistory { history, board in
        history.limits.count = 2
        let name = try #require(history.add(.text("Sofie")))
        let city = try #require(history.add(.text("Berlin")))
        history.stack.add([name, city])
        board.clearContents()
        try #require(board.setString("10115", forType: .string))
        history.poll(source: .local)
        let postalCode = try #require(history.results.first?.id)
        #expect(history.library.clips[name] == nil)
        #expect(history.stack.ids == [city, postalCode])
        #expect(history.stack.state == .paused && history.stackError != nil)
        let version = board.changeCount
        let next = try #require(history.stack.entries.first?.id)
        #expect(!history.takeFromStack(next, viaPasteKey: true) { true })
        #expect(board.changeCount == version)
        history.stack.start()
        #expect(history.stackError == nil)
        #expect(history.takeFromStack(nil))
        #expect(board.string(forType: .string) == "Berlin\n10115")
    }
}

@MainActor @Test func aDropThatRemovesSplitFieldsKeepsTheNewItemAndPauses() throws {
    try withHistory { history, board in
        let source = try #require(history.add(.text("First\nSecond")))
        try #require(history.splitIntoStack(source, by: .lines))
        history.limits.unpinnedBytes = 1
        let drag = NSPasteboard.withUniqueName()
        defer { drag.releaseGlobally() }
        try #require(drag.setString("New", forType: .string))
        let version = board.changeCount
        #expect(history.addDropToStack(drag, source: .local))
        let new = try #require(history.results.first?.id)
        #expect(history.library.clips[source] == nil)
        #expect(history.stack.ids == [new] && !history.stack.canUndo)
        #expect(history.stack.state == .paused && history.stackError != nil)
        #expect(board.changeCount == version)
    }
}

@MainActor @Test func aPinnedStackItemSurvivesExpiryButItsPasteCanEvictTheNextField() throws {
    try withHistory { history, board in
        let project = Project(name: "Replies", color: 2)
        history.change { $0.projects = [project] }
        history.limits.count = 1
        let first = try #require(history.add(.text("First"), to: project.id))
        history.stack.add([first])
        board.clearContents()
        try #require(board.setString("Second", forType: .string))
        history.poll(source: .local)
        #expect(history.library.clips[first]?.inHistory == false)
        #expect(history.stack.state == .collecting && history.stack.entries.count == 2)
        let entry = try #require(history.stack.entries.first)
        #expect(history.takeFromStack(entry.id) { true })
        #expect(board.string(forType: .string) == "First")
        #expect(history.stack.state == .paused && history.stackError != nil)
        #expect(history.stack.entries.isEmpty && history.results.map(\.id) == [first])
    }
}

@MainActor @Test func ordinaryPasteKeepsASkippedCopyAndLeavesTheStackIntact() throws {
    try withHistory { history, board in
        let id = try #require(history.add(.text("Queued")))
        history.stack.add([id, id])
        let before = history.library
        let entries = history.stack.entries
        let item = NSPasteboardItem()
        item.setString("Private", forType: .string)
        item.setString("", forType: .init("org.nspasteboard.ConcealedType"))
        board.clearContents()
        try #require(board.writeObjects([item]))
        let version = board.changeCount
        var pasted: [String] = []
        // The user presses Command V before the next timer tick.
        let sent = history.takeFromStack(entries[0].id, viaPasteKey: true) {
            pasted.append(board.string(forType: .string) ?? "")
            return true
        }
        #expect(sent && pasted == ["Private"] && board.changeCount == version)
        #expect(history.stack.entries.map(\.id) == entries.map(\.id) && history.useClipboardForPasteKey)
        #expect(history.library == before)
        #expect(try history.store.load() == before)
        board.clearContents()
        try #require(board.setString("Allowed", forType: .string))
        history.poll()
        #expect(!history.useClipboardForPasteKey && history.stack.entries.count == 3)
        #expect(history.takeFromStack(entries[0].id, viaPasteKey: true) { true })
        #expect(history.stack.entries.first?.id == entries[1].id && board.string(forType: .string) == "Queued")
    }
}

@MainActor @Test func excludedAndPausedCopiesReleaseOnlyTheOrdinaryPasteKey() throws {
    try withHistory { history, board in
        let id = try #require(history.add(.text("Queued")))
        history.stack.add([id])
        let editor = Source(name: "Private", bundleID: "org.example.private")
        history.excluded = [editor.bundleID]
        board.clearContents()
        board.setString("Excluded", forType: .string)
        history.poll(source: .local, leaving: editor)
        #expect(history.useClipboardForPasteKey && history.stack.state == .collecting)
        history.stack.start()
        #expect(!history.useClipboardForPasteKey)
        history.paused = true
        board.clearContents()
        board.setString("During pause", forType: .string)
        history.paused = false
        #expect(history.useClipboardForPasteKey)
        let version = board.changeCount
        #expect(!history.takeFromStack(nil, viaPasteKey: true) { false })
        #expect(board.changeCount == version && history.stack.ids == [id])
        history.bindings.next = .alternate
        #expect(!history.useClipboardForPasteKey)
        #expect(history.takeFromStack(nil) { true })
        #expect(board.string(forType: .string) == "Queued" && history.stack.state == .closed)
        #expect(history.library.clips.count == 1)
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

@MainActor @Test func splitStackKeepsOriginalAndPastesIndividualFieldsInOrder() throws {
    try withHistory { history, board in
        let text = "  Zoë \t東京\r\n\t  \t  Zoë \u{2028}🚲\n"
        let original = try Capture.editedText(NSAttributedString(string: text), rich: true)
        let id = try #require(history.add(original))
        let other = try #require(history.add(.text("Later")))
        let library = history.library
        let version = board.changeCount
        #expect(history.splitIntoStack(id, by: .cells))
        let entries = history.stack.entries
        #expect(entries.map(\.fragment) == ["  Zoë ", "東京", "  Zoë ", "🚲"])
        #expect(Set(entries.map(\.id)).count == 4 && history.stack.state == .collecting)
        #expect(history.library == library && board.changeCount == version)
        let repeated = try #require(entries.dropFirst(2).first)
        #expect(!history.takeFromStack(repeated.id) { false })
        #expect(history.stack.entries.count == 4 && history.results.first?.id == other)
        history.stack.start()
        #expect(history.takeFromStack(repeated.id) { true })
        #expect(board.string(forType: .string) == "  Zoë " && board.data(forType: .rtf) == nil)
        #expect(history.stack.entries.first?.id == entries.first?.id && history.results.first?.id == id)
        #expect(!history.takeFromStack(repeated.id))
        let draft = try history.makeStackDraft()
        #expect(draft.text == "  Zoë \n東京\n🚲" && draft.stackEntries == Set(history.stack.entries.map(\.id)))
        #expect(history.takeFromStack(nil))
        history.poll(source: .local)
        #expect(board.string(forType: .string) == draft.text && history.stack.state == .closed)
        #expect(history.library.clips.count == 2 && history.library.clips[id]?.text == text)
        #expect(try history.capture(id).payload == original.payload)
        #expect(try history.store.load() == history.library)
    }
}

@MainActor @Test func splitStackUndoKeepsNewCopiesAndOnlyReplacesTheChosenEntry() throws {
    try withHistory { history, _ in
        let id = try #require(history.add(.text("Red\tBlue\r\n\nGreen")))
        let other = try #require(history.add(.text("Orange")))
        history.stack.add([id, id])
        let pair = history.stack.entries.map(\.id)
        #expect(history.splitIntoStack(id, by: .lines, replacing: pair[1]))
        #expect(history.stack.entries.map(\.fragment) == [nil, "Red\tBlue", "Green"])
        #expect(!history.splitIntoStack(id, by: .lines, replacing: pair[1]))
        #expect(history.stackError != nil)
        history.stack.add([other])
        history.stack.undo()
        #expect(history.stack.entries.prefix(2).map(\.id) == pair && history.stack.ids == [id, id, other])
        #expect(history.stackError == nil)
        history.stack.pause()
        #expect(history.splitIntoStack(id, by: .cells))
        #expect(history.stack.state == .paused && history.stack.entries.count == 6)
        history.stack.undo()
        #expect(history.stack.ids == [id, id, other])
    }
}

@MainActor @Test func spreadsheetCellsKeepQuotedTabsNewlinesAndQuotes() throws {
    try withHistory { history, board in
        let text = "Name\t\"Address\nLine 2\"\t\"Use \"\"B\"\"\tentrance\"\r\n東京\t\"  Zoë  \"\t\"\""
        let id = try #require(history.add(.text(text)))
        let version = board.changeCount
        #expect(history.splitIntoStack(id, by: .cells))
        let values = ["Name", "Address\nLine 2", "Use \"B\"\tentrance", "東京", "  Zoë  "]
        #expect(history.stack.entries.compactMap(\.fragment) == values)
        #expect(try history.makeStackDraft().text == values.joined(separator: "\n"))
        #expect(board.changeCount == version)
        let first = try #require(history.stack.entries.first)
        #expect(history.takeFromStack(first.id))
        let address = try #require(history.stack.entries.first)
        #expect(history.takeFromStack(address.id))
        #expect(board.string(forType: .string) == values[1])
        #expect(try history.capture(id).clip.text == text)
    }
}

@Test func splitCommaAndSemicolonRowsRespectQuotesAndSeparatorSpacing() throws {
    let list = "\u{FEFF}\"Berg, Sofie\",  \tLondon  , , \"  020  \" ,\"\" \r\n\"Two\r\nlines\", \"Say \"\"hi\"\"\", 17;23"
    let fields = try PasteStack.Split.commas.values(in: list)
    #expect(fields == ["Berg, Sofie", "London", "  020  ", "Two\r\nlines", "Say \"hi\"", "17;23"])

    let prices = "Kaffee; 4,25; \"Brot; groß\"; 4,25\r\n東京; \"A\tB\""
    let values = try PasteStack.Split.semicolons.values(in: prices)
    #expect(values == ["Kaffee", "4,25", "Brot; groß", "4,25", "東京", "A\tB"])
}

@MainActor @Test func splitRejectsBrokenCSVWithoutChangingTheClipboardStackOrUndo() throws {
    try withHistory { history, board in
        let first = try #require(history.add(.text("Keep")))
        let second = try #require(history.add(.text("Also keep")))
        history.stack.add([first, second])
        history.stack.reverse()
        let before = history.stack.entries.map(\.id)
        let version = board.changeCount
        for invalid in ["One,Two,\"Incomplete", "One,Two,\"End\"extra", "One,Two,End\""] {
            let id = try #require(history.add(.text(invalid)))
            #expect(!history.splitIntoStack(id, by: .commas))
            #expect(history.notice?.contains("double quotes") == true)
            #expect(history.stack.entries.map(\.id) == before)
        }
        history.stack.undo()
        #expect(history.stack.ids == [first, second])
        #expect(board.changeCount == version)
    }
}

@Test func splitLeavesPlainQuotesAndUnfinishedCellsIntact() throws {
    let text = "\"A\" and B\t3\"\r\n\"C\tD"
    #expect(try PasteStack.Split.cells.values(in: text) == ["\"A\" and B", "3\"", "\"C", "D"])
    #expect(try PasteStack.Split.lines.values(in: "\"A\"\t\"B\nC\"") == ["\"A\"\t\"B", "C\""])
}

@MainActor @Test func splitStackDiscardsStaleFieldsOnEditsAndDeletes() throws {
    try withHistory { history, _ in
        let id = try #require(history.add(.text("Old\nValue")))
        history.stack.add([id])
        #expect(history.splitIntoStack(id, by: .lines))
        history.stack.reverse()
        #expect(history.replace(id, with: .text("New\nValue")))
        history.stack.undo()
        #expect(history.stack.ids == [id])
        #expect(try history.makeStackDraft().text == "New\nValue")
        #expect(history.splitIntoStack(id, by: .lines))
        history.stack.reverse()
        history.change { $0.delete([id]) }
        history.stack.undo()
        #expect(history.stack.entries.isEmpty)
    }
}

@MainActor @Test func splitStackRejectsEmptyOrExcessFieldsWithoutChangingClipboardOrQueue() throws {
    try withHistory { history, board in
        let single = try #require(history.add(.text("\t \nRed\n  ")))
        let limit = try #require(history.add(.text(String(repeating: "A\n \n", count: 1_000))))
        let large = try #require(history.add(.text(String(repeating: "A\n", count: 1_001))))
        let version = board.changeCount
        #expect(!history.splitIntoStack(single, by: .cells))
        #expect(history.stack.state == .closed)
        #expect(history.splitIntoStack(limit, by: .lines))
        #expect(history.stack.entries.count == 1_000)
        #expect(!history.splitIntoStack(large, by: .lines))
        #expect(history.stack.entries.count == 1_000 && board.changeCount == version)
        history.stack.undo()
        #expect(history.stack.entries.isEmpty)
    }
}

@MainActor @Test func splitStackKeepsFilesAndRichTextAlongsidePlainFields() throws {
    try withHistory { history, board in
        let item = try #require(history.add(.text("One\nTwo")))
        let path = "file:///tmp/Invoice.pdf"
        let file = Format(type: NSPasteboard.PasteboardType.fileURL.rawValue, data: Data(path.utf8))
        let id = try #require(history.add(Capture.describe(Payload(items: [[file]]), source: .local)))
        let styled = try Capture.editedText(NSAttributedString(string: "Three"), rich: true)
        let last = try #require(history.add(styled))
        #expect(!history.splitIntoStack(id, by: .lines))
        #expect(history.splitIntoStack(item, by: .lines))
        history.stack.add([id, last])
        #expect(try history.makeStackDraft().text == "One\nTwo\n/tmp/Invoice.pdf\nThree")
        #expect(history.takeFromStack(nil) { true })
        let items = try #require(board.pasteboardItems)
        #expect(items.compactMap { $0.string(forType: .string) } == ["One", "Two", "Three"])
        #expect(items.compactMap { $0.string(forType: .fileURL) } == [path])
        #expect(items.last?.data(forType: .rtf) != nil)
        #expect(history.results.map(\.id) == [item, id, last])
    }
}

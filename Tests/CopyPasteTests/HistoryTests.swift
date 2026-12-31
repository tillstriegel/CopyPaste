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

@MainActor func withAsyncHistory(_ run: (History) async throws -> Void) async throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let board = NSPasteboard.withUniqueName()
    let defaults = try #require(UserDefaults(suiteName: folder.lastPathComponent))
    defer {
        board.releaseGlobally()
        defaults.removePersistentDomain(forName: folder.lastPathComponent)
        try? FileManager.default.removeItem(at: folder)
    }
    let history = try History(store: Store(directory: folder), board: board, defaults: defaults)
    try await run(history)
}

@MainActor @Test func confirmationsYieldToFilterAndSelectionControlsButErrorsRemain() throws {
    try withHistory { history, _ in
        let first = try #require(history.add(.text("One")))
        history.add(.text("Two"))
        let project = Project(name: "Replies", color: 2, members: [first])
        history.change { $0.projects = [project] }
        let app = Source(name: "Mail", bundleID: "test.mail")
        history.setOpeningProject(project.id, for: app)
        #expect(history.notice != nil)
        history.filter.kind = .text
        #expect(history.notice == nil)
        history.setOpeningProject(nil, for: app)
        history.selectAll()
        #expect(history.notice == nil && history.selection.count == 2)

        let now = Date()
        history.showConfirmation("Saved", now: now)
        history.dismissConfirmation(ifDueBy: now.addingTimeInterval(3))
        #expect(history.notice == "Saved")
        history.dismissConfirmation(ifDueBy: now.addingTimeInterval(4))
        #expect(history.notice == nil)
        history.showConfirmation("Saved", now: now)
        history.notice = AppError.damagedItem.message
        history.dismissConfirmation(ifDueBy: now.addingTimeInterval(5))
        history.show(project.id)
        #expect(history.notice == AppError.damagedItem.message)
    }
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
        #expect(history.write(history.selected, plain: false) != nil)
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

@MainActor @Test func shelfAndEditorWritesCannotOverwriteACopyBeforeTheNextPoll() throws {
    try withHistory { history, board in
        let id = try #require(history.add(.text("Selected")))
        board.clearContents()
        try #require(board.setString("Just copied", forType: .string))
        let version = board.changeCount
        #expect(history.write([id], plain: false) == nil)
        #expect(history.notice == Capture.clipboardChanged.message)
        #expect(board.changeCount == version && history.library.clips[id]?.lastPasted == nil)
        history.poll(source: .local)
        #expect(history.results.first?.text == "Just copied")
        #expect(history.write([id], plain: false) != nil)
        #expect(history.notice == nil && board.string(forType: .string) == "Selected")

        let item = NSPasteboardItem()
        item.setString("Skipped", forType: .string)
        item.setData(Data(), forType: .init("org.nspasteboard.ConcealedType"))
        board.clearContents()
        try #require(board.writeObjects([item]))
        let original = history.library
        let selection = NSAttributedString(string: "From the editor")
        #expect(!history.copyFromEditor(selection, rich: false))
        #expect(board.string(forType: .string) == "Skipped")
        history.poll(source: .local)
        #expect(history.copyFromEditor(selection, rich: false))
        history.poll(source: .local)
        #expect(board.string(forType: .string) == "From the editor")
        #expect(history.library == original)
    }
}

private final class DelayedCopy: NSObject, NSPasteboardItemDataProvider {
    let onRead: @MainActor @Sendable () -> Void

    init(onRead: @escaping @MainActor @Sendable () -> Void) { self.onRead = onRead }

    func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
        item.setString("Earlier copy", forType: type)
        if Thread.isMainThread { MainActor.assumeIsolated(onRead) }
    }
}

@MainActor @Test func aNestedPollDoesNotConsumeANewerCopy() throws {
    try withHistory { history, board in
        history.stack.start()
        let provider = DelayedCopy {
            history.board.clearContents()
            history.board.setString("Later copy", forType: .string)
            history.poll(source: .local)
        }
        let item = NSPasteboardItem()
        try #require(item.setDataProvider(provider, forTypes: [.string]))
        board.clearContents()
        try #require(board.writeObjects([item]))
        history.poll(source: .local)
        #expect(board.string(forType: .string) == "Later copy")
        #expect(history.library.clips.isEmpty)
        history.poll(source: .local)
        history.poll(source: .local)
        #expect(history.results.map(\.text) == ["Later copy"])
        #expect(history.stack.ids == history.results.map(\.id))
    }
}

@MainActor @Test func aClipboardReadCannotCrossAPauseOrSessionSwitch() throws {
    try withHistory { history, board in
        let id = try #require(history.add(.text("Keep")))
        let original = history.library
        for session in [true, false] {
            if !session { history.stack.add([id]) }
            let provider = DelayedCopy {
                if session {
                    history.sessionInactive = true
                    history.sessionInactive = false
                } else {
                    history.paused = true
                    history.paused = false
                }
            }
            let item = NSPasteboardItem()
            try #require(item.setDataProvider(provider, forTypes: [.string]))
            board.clearContents()
            try #require(board.writeObjects([item]))
            history.poll()
            history.poll()
            #expect(history.library == original)
            if !session { #expect(history.useClipboardForPasteKey) }
        }
        history.sessionInactive = true
        board.clearContents()
        board.setString("Before returning", forType: .string)
        history.poll()
        #expect(history.write([id], plain: false) == nil)
        history.sessionInactive = false
        history.poll()
        #expect(board.string(forType: .string) == "Before returning")
        #expect(try history.store.load() == original)
        board.clearContents()
        board.setString("After returning", forType: .string)
        history.poll()
        #expect(history.results.map(\.text) == ["After returning", "Keep"])
    }
}

@MainActor @Test func aDelayedCopyCannotBypassNewPrivacySettings() throws {
    try withHistory { history, board in
        let editor = Source(name: "Editor", bundleID: "org.example.editor")
        let drop = NSPasteboard.withUniqueName()
        defer { drop.releaseGlobally() }
        history.stack.start()
        for pasteboard in [board, drop] {
            history.excluded = []
            let provider = DelayedCopy { history.excluded.append(editor.bundleID) }
            let item = NSPasteboardItem()
            try #require(item.setDataProvider(provider, forTypes: [.string]))
            pasteboard.clearContents()
            try #require(pasteboard.writeObjects([item]))
            if pasteboard === drop {
                #expect(!history.addDropToStack(drop, source: editor))
            } else {
                history.poll(source: .local, leaving: editor)
            }
            #expect(history.excluded == [editor.bundleID])
            #expect(history.results.isEmpty && history.stack.entries.isEmpty)
        }
        board.clearContents()
        try #require(board.setString("Safe", forType: .string))
        history.poll(source: .local)
        #expect(history.results.map(\.text) == ["Safe"])
        #expect(try history.store.load() == history.library)
    }
}

@MainActor @Test func pasteAndEditorWritesCannotReplaceACopyDuringADelayedRead() throws {
    try withHistory { history, board in
        let id = try #require(history.add(.text("Queued")))
        history.stack.add([id])
        let provider = DelayedCopy {
            history.board.clearContents()
            history.board.setString("Later", forType: .string)
            #expect(!history.takeFromStack(nil))
            #expect(history.write([id], plain: false) == nil)
            #expect(!history.copyFromEditor(NSAttributedString(string: "Editor"), rich: false))
        }
        let item = NSPasteboardItem()
        try #require(item.setDataProvider(provider, forTypes: [.string]))
        board.clearContents()
        try #require(board.writeObjects([item]))
        history.poll()
        #expect(board.string(forType: .string) == "Later")
        #expect(history.library.clips[id]?.lastPasted == nil)
        history.poll()
        #expect(history.stack.ids.compactMap { history.library.clips[$0]?.text } == ["Queued", "Later"])
        #expect(history.takeFromStack(nil))
        #expect(board.string(forType: .string) == "Queued\nLater")
    }
}

@MainActor @Test func aChangeWhileFinishingStackCollectionCancelsDelivery() throws {
    try withHistory { history, board in
        let id = try #require(history.add(.text("Queued")))
        history.stack.add([id])
        let provider = DelayedCopy {
            history.board.clearContents()
            history.board.setString("Changed again", forType: .string)
        }
        let item = NSPasteboardItem()
        try #require(item.setDataProvider(provider, forTypes: [.string]))
        board.clearContents()
        try #require(board.writeObjects([item]))
        #expect(!history.takeFromStack(nil) {
            Issue.record("Do not send a paste after another app changed the clipboard.")
            return true
        })
        #expect(board.string(forType: .string) == "Changed again")
        #expect(history.stackError == Capture.clipboardChanged.message && history.stack.ids == [id])
        history.poll()
        #expect(history.stack.ids.compactMap { history.library.clips[$0]?.text } == ["Queued", "Changed again"])
    }
}

@MainActor @Test func aDelayedCopyCannotPasteARemovedFieldOrAnEditedSource() throws {
    for editSource in [false, true] {
        try withHistory { history, board in
            let first = try #require(history.add(.text("First")))
            let last = try #require(history.add(.text("Last")))
            history.stack.add([first, last])
            let entry = try #require(history.stack.entries.first?.id)
            let provider = DelayedCopy {
                if editSource { history.replace(first, with: .text("Edited")) }
                else { history.stack.remove(entry) }
            }
            let item = NSPasteboardItem()
            try #require(item.setDataProvider(provider, forTypes: [.string]))
            board.clearContents()
            try #require(board.writeObjects([item]))
            let version = board.changeCount
            #expect(!history.takeFromStack(editSource ? nil : entry) {
                Issue.record("Do not deliver a stale stack selection.")
                return true
            })
            #expect(board.changeCount == version && board.string(forType: .string) == "Earlier copy")
            #expect(history.stackError != nil && history.library.clips[first]?.lastPasted == nil)
            let remaining = history.stack.ids.compactMap { history.library.clips[$0]?.text }
            #expect(remaining == (editSource ? ["Edited", "Last", "Earlier copy"] : ["Last", "Earlier copy"]))
        }
    }
}

@MainActor @Test func aDeferredCopyStillChecksTheAppThatJustLostFocus() throws {
    try withHistory { history, board in
        history.stack.start()
        let vault = Source(name: "Passwords", bundleID: "com.apple.Passwords")
        let editor = Source(name: "Editor", bundleID: "org.example.editor")
        let provider = DelayedCopy {
            history.board.clearContents()
            history.board.setString("Private", forType: .string)
            history.poll(source: editor, leaving: vault)
            history.poll(source: .local, leaving: editor)
        }
        let item = NSPasteboardItem()
        try #require(item.setDataProvider(provider, forTypes: [.string]))
        board.clearContents()
        try #require(board.writeObjects([item]))
        history.poll(source: .local)
        #expect(board.string(forType: .string) == "Private")
        history.poll(source: .local)
        #expect(history.stack.ids.isEmpty && history.results.isEmpty)
        board.clearContents()
        try #require(board.setString("Next", forType: .string))
        history.poll(source: editor)
        #expect(history.results.map(\.text) == ["Next"])
        #expect(history.results.first?.source == editor)
    }
}

@MainActor @Test func resumingAnIgnoredAppDoesNotSaveItsLastCopy() throws {
    try withHistory { history, board in
        let editor = Source(name: "Private", bundleID: "org.example.private")
        history.excluded = [editor.bundleID, "org.example.other"]
        let queued = try #require(history.add(.text("Queued")))
        history.stack.add([queued])
        board.clearContents()
        try #require(board.setString("Before resuming", forType: .string))
        let version = board.changeCount

        history.excluded.removeAll { $0 == editor.bundleID }
        history.poll(source: editor)
        #expect(history.stack.ids == [queued] && history.useClipboardForPasteKey)
        #expect(history.results.map(\.text) == ["Queued"])
        #expect(try history.store.load().clips.count == 1)
        #expect(board.changeCount == version)

        board.clearContents()
        try #require(board.setString("After resuming", forType: .string))
        history.poll(source: editor)
        #expect(history.results.map(\.text) == ["After resuming", "Queued"])
        #expect(history.stack.ids == [queued, history.results[0].id])
        #expect(!history.useClipboardForPasteKey)
    }
}

@MainActor @Test func ignoringAnAppKeepsAPendingCopyFromAnotherApp() throws {
    try withHistory { history, board in
        let editor = Source(name: "Editor", bundleID: "org.example.editor")
        board.clearContents()
        try #require(board.setString("A new note", forType: .string))
        history.excluded.append("org.example.private")
        history.poll(source: editor)
        #expect(history.results.map(\.text) == ["A new note"])
    }
}

@MainActor @Test func timedPauseResumesWithoutImportingPrivateCopies() throws {
    try withHistory { history, board in
        let now = Date()
        history.pause(for: .fifteenMinutes, now: now)
        let deadline = now.addingTimeInterval(900)
        #expect(history.resumeAt == deadline)
        board.clearContents()
        board.setString("Before restart", forType: .string)
        history.poll(source: .local)
        let reopened = try History(store: history.store, board: board, defaults: history.defaults)
        reopened.stack.start()
        reopened.resumeIfDue(at: deadline.addingTimeInterval(-1))
        #expect(reopened.paused)
        #expect(reopened.results.isEmpty)
        board.clearContents()
        board.setString("Last private copy", forType: .string)
        reopened.resumeIfDue(at: deadline)
        #expect(!reopened.paused && reopened.resumeAt == nil)
        reopened.poll(source: .local)
        #expect(reopened.results.isEmpty && reopened.stack.entries.isEmpty)
        board.clearContents()
        board.setString("After resume", forType: .string)
        reopened.poll(source: .local)
        #expect(reopened.results.map(\.text) == ["After resume"])
        #expect(reopened.stack.entries.count == 1)
        let saved = try reopened.store.load()
        #expect(saved.clips.values.map(\.text) == ["After resume"])
    }
}

@MainActor @Test func passwordEntrySkipsCopiesBetweenPollsAndPreservesPauseAndStack() throws {
    try withHistory { history, board in
        history.stack.start()
        history.withoutCapture {
            board.clearContents()
            board.setString("Entered during a dialog", forType: .string)
            history.poll(source: .local)
            board.clearContents()
            board.setString("Right before closing", forType: .string)
        }
        history.poll(source: .local)
        #expect(history.library.clips.isEmpty && history.stack.entries.isEmpty)
        board.clearContents()
        board.setString("Normal copy", forType: .string)
        history.poll(source: .local)
        #expect(history.results.map(\.text) == ["Normal copy"] && history.stack.entries.count == 1)
        history.pause(for: .fiveMinutes)
        let deadline = history.resumeAt
        history.withoutCapture {
            board.clearContents()
            board.setString("While paused", forType: .string)
        }
        #expect(history.paused && history.resumeAt == deadline)
        history.paused = false
        history.poll(source: .local)
        #expect(history.results.map(\.text) == ["Normal copy"])
    }
}

@MainActor @Test func indefiniteAndExpiredPausesSurviveRestartCorrectly() throws {
    try withHistory { history, board in
        history.pause(for: .fiveMinutes, now: Date().addingTimeInterval(-600))
        let reopened = try History(store: history.store, board: board, defaults: history.defaults)
        #expect(!reopened.paused && reopened.resumeAt == nil)
        reopened.pause(for: .oneHour)
        reopened.paused = false
        #expect(reopened.resumeAt == nil)
        reopened.pause(for: .fiveMinutes)
        reopened.pause(for: nil)
        let manual = try History(store: history.store, board: board, defaults: history.defaults)
        manual.resumeIfDue(at: .distantFuture)
        #expect(manual.paused && manual.resumeAt == nil)
    }
}

@MainActor @Test func pastePromotesExistingItemsInOutputOrder() throws {
    try withHistory { history, board in
        let a = try #require(history.add(.text("a")))
        let b = try #require(history.add(.text("b")))
        let c = try #require(history.add(.text("c")))
        history.stack.add([b, a, b])
        #expect(history.write([a, UUID()], plain: false) == nil)
        #expect(history.write(history.stack.ids, plain: false, copyOnly: true) != nil)
        #expect(history.results.map(\.id) == [c, b, a])
        let version = try #require(history.write([a], plain: true))
        #expect(version == board.changeCount)
        #expect(history.results.map(\.id) == [a, c, b])
        #expect(history.write(history.stack.ids, plain: false) != nil)
        history.poll(source: .local)
        #expect(board.string(forType: .string) == "b\na\nb")
        #expect(history.stack.ids == [b, a, b])
        #expect(history.results.map(\.id) == [b, a, c])
        let saved = try history.store.load()
        #expect(saved.results(project: nil, filter: Filter()).map(\.id) == [b, a, c])
    }
}

@MainActor @Test func pasteFromProjectRestoresHistoryWithoutReorderingPins() throws {
    try withHistory { history, _ in
        let project = Project(name: "Pins", color: 1)
        history.change { $0.projects = [project] }
        let a = try #require(history.add(.text("a"), to: project.id))
        let b = try #require(history.add(.text("b"), to: project.id))
        history.prune(clear: true)
        let c = try #require(history.add(.text("c")))
        history.show(project.id)
        history.change { $0.clips[b]?.title = "Renamed" }
        #expect(history.write([b], plain: false) != nil)
        #expect(history.results.map(\.id) == [a, b])
        history.show(nil)
        #expect(history.results.map(\.id) == [b, c])
        #expect(history.results.first?.title == "Renamed")
        history.undo()
        #expect(history.results.first?.title == "")
        #expect(history.results.map(\.id) == [b, c])
    }
}

@MainActor @Test func pasteDoesNotResetCopyAge() throws {
    try withHistory { history, _ in
        let id = try #require(history.add(.text("old")))
        history.change { $0.clips[id]?.date = .distantPast }
        #expect(history.write([id], plain: false) != nil)
        history.filter = Filter(period: .recent(1))
        #expect(history.results.isEmpty)
        history.prune()
        #expect(history.library.clips[id] == nil)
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

@MainActor @Test func localImageSearch() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let board = NSPasteboard.withUniqueName()
    let defaults = try #require(UserDefaults(suiteName: directory.lastPathComponent))
    defer {
        board.releaseGlobally()
        defaults.removePersistentDomain(forName: directory.lastPathComponent)
        try? FileManager.default.removeItem(at: directory)
    }
    let image = NSImage(size: NSSize(width: 640, height: 110))
    image.lockFocus()
    NSColor.white.setFill()
    NSRect(x: 0, y: 0, width: 640, height: 110).fill()
    NSString(string: "Orchid Garden").draw(at: NSPoint(x: 32, y: 20),
        withAttributes: [.foregroundColor: NSColor.black, .font: NSFont.systemFont(ofSize: 52)])
    image.unlockFocus()
    let bytes = try #require(image.tiffRepresentation)
    let payload = Payload(items: [[Format(type: NSPasteboard.PasteboardType.tiff.rawValue, data: bytes)]])
    let history = try History(store: Store(directory: directory), board: board, defaults: defaults)
    let capture = Capture.describe(payload, source: .local)
    let id = try #require(history.add(capture))
    history.filter.query = "orchid"
    for _ in 0..<1200 {
        if !history.results.isEmpty { break }
        try await Task.sleep(for: .milliseconds(100))
    }
    #expect(history.results.first?.id == id)
    let reopened = try Store(directory: directory).load()
    let persisted = try #require(reopened.clips[id]?.recognizedText)
    #expect(persisted.localizedStandardContains("Garden"))
    #expect(persisted == history.results.first?.recognizedText)
    #expect(persisted.localizedStandardContains("Orchid"))
    #expect(reopened.results(project: nil, filter: history.filter).first?.id == id)
    history.show(nil)
    #expect(history.results.first?.recognizedText == persisted)
    history.filter.query = "garden"
    #expect(history.results.map(\.id) == [id])
    history.change { $0.delete([id]) }
    history.indexImages = false
    let newCapture = Capture.describe(payload, source: .local)
    let newID = try #require(history.add(newCapture))
    let task = Task { await history.recognize(newID, extract: true) }
    try await Task.sleep(for: .milliseconds(1))
    history.prune(clear: true)
    await task.value
    #expect(try history.store.load().clips.isEmpty)
}

@MainActor @Test func metadataOnlyChangesSurviveRestart() throws {
    try withHistory { history, _ in
        let id = try #require(history.add(.text("Invoice")))
        let project = Project(name: "Work", color: 0)
        history.change {
            $0.clips[id]?.title = "July bill"
            $0.projects.append(project)
            $0.pin([id], to: project.id)
        }
        history.prune(clear: true)
        let restored = try history.store.load()
        #expect(restored == history.library)
        #expect(restored.clips[id]?.title == "July bill")
        #expect(restored.clips[id]?.inHistory == false)
        #expect(restored.results(project: nil, filter: Filter()).isEmpty)
        #expect(restored.results(project: project.id, filter: Filter()).map(\.id) == [id])
    }
}

@MainActor @Test func stackAndMultipleProjects() throws {
    try withHistory { history, board in
        history.stack.start()
        for word in ["one", "two", "three"] {
            board.clearContents()
            board.setString(word, forType: .string)
            history.poll(source: .local)
        }
        let ids = history.stack.ids
        #expect(ids.count == 3)
        #expect(history.results.map(\.id) == ids.reversed())
        #expect(history.write(ids, plain: false) != nil)
        #expect(board.string(forType: .string) == "one\ntwo\nthree")
        history.poll(source: .local)
        #expect(history.stack.ids == ids)
        let projects = (0..<200).map { Project(name: "Project \($0)", color: $0 % 8) }
        history.change { library in
            library.projects = projects
            for project in projects { library.pin(ids, to: project.id) }
        }
        history.prune(clear: true)
        history.cycle(-1)
        #expect(history.project == projects.last?.id)
        #expect(history.results.map(\.id) == ids)
        history.change { $0.delete([ids[0]]) }
        #expect(history.stack.ids == Array(ids.dropFirst()))
        let restored = try history.store.load()
        #expect(restored.projects.count == 200)
        #expect(restored.projects.allSatisfy { $0.members == Array(ids.dropFirst()) })
        history.cycle(1)
        #expect(history.project == nil)
        #expect(history.results.isEmpty)
    }
}

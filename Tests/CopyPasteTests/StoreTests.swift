import AppKit
import SQLite3
import Testing
@testable import CopyPaste

private func withDatabase(_ run: (Store, OpaquePointer, UUID) throws -> Void) throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: url) }
    let store = try Store(directory: url)
    var handle: OpaquePointer?
    let result = sqlite3_open(url.appendingPathComponent("Library.sqlite").path, &handle)
    defer { sqlite3_close(handle) }
    try #require(result == SQLITE_OK)
    let other = try #require(handle)
    let item = Capture.text("Example")
    let library = Library(clips: [item.clip.id: item.clip])
    try store.save(from: Library(), to: library, payloads: [item.clip.id: item.payload])
    try run(store, other, item.clip.id)
}

@Test func busyLibraryExplainsHowToRetryAndKeepsTheOriginalData() throws {
    try withDatabase { store, other, id in
        let before = try store.load()
        var after = before
        after.clips[id]?.title = "Renamed"
        try #require(sqlite3_exec(other, "BEGIN IMMEDIATE", nil, nil, nil) == SQLITE_OK)
        do {
            try store.save(from: before, to: after)
            Issue.record("The second writer must wait for the first one.")
        } catch {
            #expect(error.localizedDescription == "The clipboard library is busy. Try again in a moment.")
        }
        try #require(sqlite3_exec(other, "ROLLBACK", nil, nil, nil) == SQLITE_OK)
        #expect(try store.load() == before)
        try store.save(from: before, to: after)
        #expect(try store.load() == after)
    }
}

@Test func aFailedInsertRollsBackItsProjectAndCanBeRetried() throws {
    try withDatabase { store, other, original in
        let before = try store.load()
        let item = Capture.text("New item")
        let id = item.clip.id
        var after = before
        after.clips[id] = item.clip
        after.projects.append(Project(name: "New project", color: 3, members: [id, original]))
        let block = "CREATE TRIGGER reject_insert BEFORE INSERT ON clips BEGIN SELECT RAISE(FAIL,'blocked'); END"
        try #require(sqlite3_exec(other, block, nil, nil, nil) == SQLITE_OK)
        #expect(throws: AppError.self) {
            try store.save(from: before, to: after, payloads: [id: item.payload])
        }
        #expect(try store.load() == before)
        #expect(throws: AppError.self) { try store.payload(id) }
        try #require(sqlite3_exec(other, "DROP TRIGGER reject_insert", nil, nil, nil) == SQLITE_OK)
        try store.save(from: before, to: after, payloads: [id: item.payload])
        #expect(try store.load() == after)
        #expect(try store.payload(id) == item.payload)
        #expect(try store.payload(original) == Capture.text("Example").payload)
    }
}

@Test func automaticSizeCleanupRollsBackTheCaptureIfAnOldItemCannotBeRemoved() throws {
    try withDatabase { store, other, original in
        let before = try store.load()
        let item = Capture.text("New copy")
        var after = before
        let id = after.record(item.clip)
        let target = StorageTarget(bytes: 1, ordered: after.inPasteOrder())
        let block = "CREATE TRIGGER reject_cleanup BEFORE DELETE ON clips BEGIN SELECT RAISE(FAIL,'blocked'); END"
        try #require(sqlite3_exec(other, block, nil, nil, nil) == SQLITE_OK)
        #expect(throws: AppError.self) {
            try store.save(from: before, to: after, payloads: [id: item.payload], storageTarget: target)
        }
        #expect(try store.load() == before)
        #expect(try store.payload(original) == Capture.text("Example").payload)
        #expect(throws: AppError.self) { try store.payload(id) }
        try #require(sqlite3_exec(other, "DROP TRIGGER reject_cleanup", nil, nil, nil) == SQLITE_OK)
        let expired = try store.save(from: before, to: after, payloads: [id: item.payload], storageTarget: target)
        #expect(expired == [original])
        after.removeFromHistory(expired)
        #expect(try store.load() == after)
        #expect(try store.payload(id) == item.payload)
    }
}

@Test func anOlderWindowCannotOverwriteNewProjectsOrRestoreClearedCopies() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: url) }
    let first = try Store(directory: url)
    let clip = Capture.text("Temporary")
    let original = Library(clips: [clip.clip.id: clip.clip])
    try first.save(from: Library(), to: original, payloads: [clip.clip.id: clip.payload])
    let second = try Store(directory: url)
    let older = try second.load()
    let latest = Library(projects: [Project(name: "Saved", color: 2)])
    try first.save(from: original, to: latest)

    var pending = older
    pending.projects.append(Project(name: "Notes", color: 0, members: [clip.clip.id]))
    #expect(throws: AppError.changedLibrary) { try second.save(from: older, to: pending) }
    #expect(throws: AppError.changedLibrary) {
        try second.save(from: older, to: older, payloads: [clip.clip.id: clip.payload])
    }
    #expect(try first.load() == latest)
    let refreshed = try second.load()
    try #require(refreshed == latest)
    var amended = refreshed
    amended.projects.append(Project(name: "Notes", color: 0))
    try second.save(from: refreshed, to: amended)
    #expect(try first.load() == amended)
}

@Test func backgroundReadersSeeOnlyCompleteLibraryChanges() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: url) }
    let store = try Store(directory: url)
    let copy = Capture.text("Pinned note")
    let id = copy.clip.id
    let initial = Library(clips: [id: copy.clip], projects: [Project(name: "", color: 2, members: [id])])
    try store.save(from: Library(), to: initial, payloads: [id: copy.payload])
    try await withThrowingTaskGroup(of: Void.self) { group in
        group.addTask {
            var before = initial
            for number in 1...40 {
                var after = before
                after.clips[id]?.title = String(number)
                after.projects[0].name = String(number)
                try store.save(from: before, to: after)
                before = after
            }
        }
        for _ in 0..<3 {
            group.addTask {
                for _ in 0..<40 {
                    let current = try store.load()
                    let clip = try #require(current.clips[id])
                    #expect(current.projects.first?.name == clip.title)
                    #expect(try store.payload(for: clip) == copy.payload)
                }
            }
        }
        try await group.waitForAll()
    }
    #expect(try store.load().clips[id]?.title == "40")
}

@Test func storageShowsTheDatabaseSizeAndSpaceAvailableForNewCopies() throws {
    try withDatabase { store, _, id in
        let saved = try store.load()
        let large = Payload(items: [[Format(type: "test", data: Data(repeating: 1, count: 260_000))]])
        try store.save(from: saved, to: saved, payloads: [id: large])
        let full = try store.usage()
        #expect(full.fileBytes >= 260_000 && full.reusableBytes < 260_000)
        try store.save(from: saved, to: Library())
        let cleared = try store.usage()
        #expect(cleared.fileBytes == full.fileBytes && cleared.reusableBytes > 250_000)
    }
}

@Test(arguments: [false, true])
func markingALargeItemAsPastedDoesNotDuplicateItsStoredContent(text: Bool) throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = try Store(directory: folder)
    let data = text ? Data(String(repeating: "Large note 👩🏽‍💻\n", count: 16_384).utf8) :
        Data(repeating: 93, count: 2 * 1024 * 1024)
    let type = text ? NSPasteboard.PasteboardType.string.rawValue : "large.sample"
    let payload = Payload(items: [[Format(type: type, data: data)]])
    let clip = Capture.describe(payload, source: .local).clip
    let id = clip.id
    var before = Library(clips: [id: clip])
    try store.save(from: Library(), to: before, payloads: [id: payload])
    let usage = try store.usage()
    for label in ["", "Revised label", "Résumé", "部門 A"] {
        var after = before
        after.markPasted([id], at: Date())
        after.clips[id]?.title = label
        try store.save(from: before, to: after)
        let current = try store.usage()
        #expect(current.fileBytes == usage.fileBytes && current.reusableBytes == usage.reusableBytes)
        let reopened = try Store(directory: folder)
        #expect(try reopened.load() == after)
        #expect(try reopened.payload(for: clip) == payload)
        before = after
    }
}

@Test func largeProjectMoveRollsBackAndRetriesAcrossMixedItems() throws {
    try withDatabase { store, other, original in
        let initial = try store.load()
        var saved = initial
        var payloads: [UUID: Payload] = [:]
        let attachment = Payload(items: [[Format(type: "example.data", data: Data(repeating: 3, count: 420_000))]])
        let file = Capture.describe(attachment, source: .local)
        let note = Capture.text(String(repeating: "東京\n", count: 2_000))
        let items = [file, note] + (1...1_050).map { Capture.text("Ticket \($0)") }
        for item in items {
            saved.clips[item.clip.id] = item.clip
            payloads[item.clip.id] = item.payload
        }
        try store.save(from: initial, to: saved, payloads: payloads)
        let sizes = try store.itemSizes()
        let project = Project(name: "Tickets", color: 3)
        var moved = saved
        moved.projects.append(project)
        try moved.moveToProject(items.map(\.clip.id), from: nil, to: project.id)
        moved.delete([original])

        try #require(sqlite3_exec(other, "BEGIN; SELECT metadata FROM clips;", nil, nil, nil) == SQLITE_OK)
        #expect(throws: AppError.self) { try store.save(from: saved, to: moved) }
        try #require(sqlite3_exec(other, "ROLLBACK", nil, nil, nil) == SQLITE_OK)
        #expect(try store.load() == saved)
        try store.save(from: saved, to: moved)
        #expect(try store.load() == moved)
        #expect(try store.itemSizes()[file.clip.id] == sizes[file.clip.id])
        #expect(try store.payload(for: file.clip) == attachment)
        #expect(try store.payload(for: note.clip) == note.payload)
        #expect(throws: AppError.self) { try store.payload(original) }
    }
}

@Test func largeItemMetadataCanRollBackAndGrowBeyondTheOriginalSpace() throws {
    try withDatabase { store, other, id in
        let payload = Payload(items: [[Format(type: "large.sample", data: Data(repeating: 1, count: 420_000))]])
        let old = try store.load()
        var saved = old
        saved.clips[id]?.fingerprint = payload.fingerprint
        try store.save(from: old, to: saved, payloads: [id: payload])
        var pasted = saved
        pasted.markPasted([id], at: Date())
        // A reader allows the write to start but prevents the transaction from committing.
        try #require(sqlite3_exec(other, "BEGIN; SELECT metadata FROM clips;", nil, nil, nil) == SQLITE_OK)
        #expect(throws: AppError.self) { try store.save(from: saved, to: pasted) }
        try #require(sqlite3_exec(other, "ROLLBACK", nil, nil, nil) == SQLITE_OK)
        #expect(try store.load() == saved)
        try store.save(from: saved, to: pasted)
        var indexed = pasted
        indexed.clips[id]?.recognizedText = String(repeating: "Long transcript ", count: 5_000)
        try store.save(from: pasted, to: indexed)
        #expect(try store.load() == indexed)
        try store.save(from: indexed, to: pasted)
        #expect(try store.load() == pasted)
        #expect(try store.payload(id) == payload)
    }
}

@Test func largeTranscriptChangesCommitTogetherOrRollBackTogether() throws {
    try withDatabase { store, other, id in
        let payload = try store.payload(id)
        let initial = try store.load()
        var saved = initial
        var bytes = Data(repeating: 65, count: 390_123)
        saved.clips[id]?.recognizedText = String(decoding: bytes, as: UTF8.self)
        try store.save(from: initial, to: saved)
        let before = try store.usage()

        var updated = saved
        for offset in [0, 94_345, 214_003, bytes.count - 1] { bytes[offset] = 66 }
        updated.clips[id]?.recognizedText = String(decoding: bytes, as: UTF8.self)
        updated.markPasted([id], at: Date())
        try #require(sqlite3_exec(other, "BEGIN; SELECT id FROM clips;", nil, nil, nil) == SQLITE_OK)
        #expect(throws: AppError.self) { try store.save(from: saved, to: updated) }
        try #require(sqlite3_exec(other, "ROLLBACK", nil, nil, nil) == SQLITE_OK)
        #expect(try store.load() == saved)
        try store.save(from: saved, to: updated)
        #expect(try store.load() == updated)
        #expect(try store.usage().fileBytes == before.fileBytes)
        #expect(try store.payload(id) == payload)
    }
}

@MainActor @Test func recopyingLargeItemsReusesOnlyIntactFormatsInTheSameOrder() throws {
    try withOpenLibrary { history, other, _ in
        let large = Format(type: "test.large", data: Data(repeating: 81, count: 420_000))
        let small = Format(type: "test.small", data: Data([2]))
        let payload = Payload(items: [[large, small]])
        let source = Source(name: "Editor", bundleID: "test.editor")
        let id = try #require(history.add(.describe(payload, source: .local)))
        history.markPasted([id])

        // Make reinserting the attachment fail, but allow metadata changes.
        let block = "CREATE TRIGGER reject_insert BEFORE INSERT ON clips BEGIN SELECT RAISE(FAIL,'blocked'); END"
        try #require(sqlite3_exec(other, block, nil, nil, nil) == SQLITE_OK)
        let repeated = history.add(.describe(payload, source: source))
        try #require(sqlite3_exec(other, "DROP TRIGGER reject_insert", nil, nil, nil) == SQLITE_OK)
        #expect(repeated == id && history.library.clips[id]?.source == source)
        #expect(history.library.clips[id]?.lastPasted == nil)

        let reordered = Payload(items: [[small, large]])
        #expect(history.add(.describe(reordered, source: source)) == id)
        #expect(try history.capture(id).payload.items[0].map(\.type) == [small.type, large.type])
        let damage = "UPDATE clips SET payload=X'001122' WHERE id='\(id.uuidString)'"
        try #require(sqlite3_exec(other, damage, nil, nil, nil) == SQLITE_OK)
        #expect(throws: AppError.damagedItem) { try history.capture(id) }
        #expect(history.add(.describe(reordered, source: .local)) == id)
        #expect(try history.store.load() == history.library)
        #expect(try history.capture(id).payload == reordered)
    }
}

@Test(arguments: [false, true])
func reclaimSpacePreservesSavedItemsAndAllowsLaterWrites(olderLibrary: Bool) async throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let url = folder.appendingPathComponent("Library.sqlite")
    if olderLibrary {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        var db: OpaquePointer?
        try #require(sqlite3_open(url.path, &db) == SQLITE_OK)
        defer { sqlite3_close(db) }
        try #require(sqlite3_exec(db, "PRAGMA auto_vacuum=NONE; VACUUM", nil, nil, nil) == SQLITE_OK)
    }
    let store = try Store(directory: folder)
    let saved = Capture.text("Pinned note")
    let id = saved.clip.id
    let project = Project(name: "Keep", color: 3, members: [id])
    let large = Payload(items: [[Format(type: "test.large", data: Data(repeating: 3, count: 520_000))]])
    let other = Capture.describe(large, source: .local)
    let initial = Library(clips: [id: saved.clip, other.clip.id: other.clip], projects: [project])
    try store.save(from: Library(), to: initial, payloads: [id: saved.payload, other.clip.id: large])
    var kept = initial
    kept.removeFromHistory(Set(initial.clips.keys))
    try store.save(from: initial, to: kept)
    let before = try store.usage()
    #expect(before.incremental != olderLibrary && before.reusableBytes > 500_000)

    var writer: OpaquePointer?
    try #require(sqlite3_open(url.path, &writer) == SQLITE_OK)
    defer { sqlite3_close(writer) }
    try #require(sqlite3_exec(writer, "BEGIN IMMEDIATE", nil, nil, nil) == SQLITE_OK)
    do {
        _ = try await store.reclaimSpace()
        Issue.record("Reclaimed space during another write")
    } catch { #expect(error.localizedDescription.contains("busy")) }
    try #require(sqlite3_exec(writer, "ROLLBACK", nil, nil, nil) == SQLITE_OK)
    #expect(try store.load() == kept)

    let after = try await store.reclaimSpace()
    #expect(after.incremental && after.fileBytes < before.fileBytes && after.reusableBytes == 0)
    let reopened = try Store(directory: folder)
    #expect(try reopened.load() == kept)
    #expect(try reopened.payload(for: saved.clip) == saved.payload)
    #expect(try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int == 0o600)
    var edited = kept
    edited.clips[id]?.title = "Renamed"
    try store.save(from: kept, to: edited)
    #expect(try reopened.load() == edited)
}

@Test func damagedItemCannotBeMistakenForUsableClipboardData() throws {
    try withDatabase { store, other, id in
        try #require(sqlite3_exec(other, "UPDATE clips SET payload=X'001122'", nil, nil, nil) == SQLITE_OK)
        #expect(try store.load().clips[id]?.text == "Example")
        #expect(throws: AppError.damagedItem) { try store.payload(id) }
        let saved = try store.load()
        let empty = Payload(items: [[]])
        #expect(throws: AppError.damagedItem) { try store.save(from: saved, to: saved, payloads: [id: empty]) }
        let bytes = try PropertyListEncoder().encode(empty).map { String(format: "%02x", $0) }.joined()
        try #require(sqlite3_exec(other, "UPDATE clips SET payload=X'\(bytes)'", nil, nil, nil) == SQLITE_OK)
        #expect(throws: AppError.damagedItem) { try store.payload(id) }
    }
}

@MainActor @Test func aRepeatedFormatCannotSilentlyReplaceTheSelectedText() throws {
    try withOpenLibrary { history, other, id in
        let board = history.board
        let version = board.changeCount
        let first = Capture.text("Example").payload.items[0]
        let second = Capture.text("Different text").payload.items[0]
        let payload = Payload(items: [first + second])
        var saved = history.library
        saved.clips[id]?.fingerprint = payload.fingerprint
        #expect(throws: AppError.damagedItem) {
            try history.store.save(from: history.library, to: saved, payloads: [id: payload])
        }
        // Simulate an existing, readable record with two values for the same pasteboard type.
        func bytes(_ value: some Encodable) throws -> String {
            try PropertyListEncoder().encode(value).map { String(format: "%02x", $0) }.joined()
        }
        let clip = try #require(saved.clips[id])
        let sql = try "UPDATE clips SET metadata=X'\(bytes(clip))', payload=X'\(bytes(payload))'"
        try #require(sqlite3_exec(other, sql, nil, nil, nil) == SQLITE_OK)
        let reopened = try History(store: history.store, board: board, defaults: history.defaults)
        #expect(reopened.results.first?.text == "Example")
        #expect(reopened.write([id], plain: false) == nil)
        #expect(reopened.notice == AppError.damagedItem.message)
        #expect(board.changeCount == version && board.string(forType: .string) == "Before")
        #expect(throws: AppError.damagedItem) { try reopened.dragItems([id], at: .zero) }
    }
}

@Test func unreadableOrMismatchedMetadataStopsLoadingBeforeAnyEdits() throws {
    try withDatabase { store, other, _ in
        try #require(sqlite3_exec(other, "UPDATE clips SET id=id || char(0) || 'other'", nil, nil, nil) == SQLITE_OK)
        #expect(throws: AppError.damagedLibrary) { try store.load() }
        try #require(sqlite3_exec(other, "UPDATE clips SET id='other'", nil, nil, nil) == SQLITE_OK)
        #expect(throws: AppError.self) { try store.load() }
        try #require(sqlite3_exec(other, "UPDATE clips SET metadata=X'001122'", nil, nil, nil) == SQLITE_OK)
        #expect(throws: AppError.self) { try store.load() }
    }
}

@Test func aBadRowLateInALargeLibraryBlocksEditsToEarlierRows() throws {
    try withDatabase { store, other, original in
        let before = try store.load()
        var saved = before
        var payloads: [UUID: Payload] = [:]
        for index in 1...1_100 {
            let item = Capture.text("Ticket \(index)")
            saved.clips[item.clip.id] = item.clip
            payloads[item.clip.id] = item.payload
        }
        try store.save(from: before, to: saved, payloads: payloads)
        #expect(try store.load() == saved)
        // Keep a valid property list but associate it with the wrong row.
        let sql = """
            CREATE TEMP TABLE last AS SELECT id, metadata FROM clips ORDER BY rowid DESC LIMIT 1;
            UPDATE clips SET metadata=(SELECT metadata FROM clips WHERE id='\(original)') WHERE id=(SELECT id FROM last);
            """
        try #require(sqlite3_exec(other, sql, nil, nil, nil) == SQLITE_OK)
        #expect(throws: AppError.damagedLibrary) { try store.load() }
        var edited = saved
        edited.clips[original]?.title = "Renamed"
        #expect(throws: AppError.damagedLibrary) { try store.save(from: saved, to: edited) }
        let restore = "UPDATE clips SET metadata=(SELECT metadata FROM last) WHERE id=(SELECT id FROM last)"
        try #require(sqlite3_exec(other, restore, nil, nil, nil) == SQLITE_OK)
        #expect(try store.load() == saved)
    }
}

@Test func invalidProjectListsCannotReplaceExistingPinsOrRepeatAClip() throws {
    try withDatabase { store, other, id in
        let project = Project(name: "Book", color: 2, members: [id])
        func write(_ list: [Project], at row: Int = 1) throws {
            let bytes = try PropertyListEncoder().encode(list).map { String(format: "%02x", $0) }.joined()
            let statement = "INSERT OR REPLACE INTO projects VALUES(\(row), X'\(bytes)')"
            try #require(sqlite3_exec(other, statement, nil, nil, nil) == SQLITE_OK)
        }
        try write([project, project])
        #expect(throws: AppError.damagedLibrary) { try store.load() }
        try write([Project(name: "Duplicate", color: 0, members: [id, id])])
        #expect(throws: AppError.damagedLibrary) { try store.load() }
        try write([Project(name: "Missing", color: 0, members: [UUID()])])
        #expect(throws: AppError.damagedLibrary) { try store.load() }
        try write([project])
        try write([], at: 2)
        #expect(throws: AppError.damagedLibrary) { try store.load() }
        try #require(sqlite3_exec(other, "DELETE FROM projects WHERE id=2", nil, nil, nil) == SQLITE_OK)
        #expect(try store.load().projects == [project])
        #expect(try store.payload(id) == Capture.text("Example").payload)
    }
}

@MainActor private func withOpenLibrary(_ run: (History, OpaquePointer, UUID) throws -> Void) throws {
    try withDatabase { store, other, id in
        let board = NSPasteboard.withUniqueName()
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            board.releaseGlobally()
        }
        board.setString("Before", forType: .string)
        let history = try History(store: store, board: board, defaults: defaults)
        try run(history, other, id)
    }
}

@MainActor @Test func storageCleanupUsesCommittedSizesAfterFailedAndSuccessfulEdits() throws {
    try withOpenLibrary { history, other, original in
        history.limits = HistoryLimits(days: 0, unpinnedBytes: 3_000)
        let edited = try #require(history.add(.text("Small")))
        let larger = Capture.text(String(repeating: "paragraph ", count: 800))
        // The size change must roll back together with the failed edit.
        try #require(sqlite3_exec(other, "BEGIN; SELECT metadata FROM clips;", nil, nil, nil) == SQLITE_OK)
        #expect(!history.replace(edited, with: larger))
        try #require(sqlite3_exec(other, "ROLLBACK", nil, nil, nil) == SQLITE_OK)
        let next = try #require(history.add(.text("Another copy")))
        #expect(history.results.map(\.id) == [next, edited, original])
        try #require(history.replace(edited, with: larger))
        let last = try #require(history.add(.text("One more")))
        #expect(history.results.map(\.id) == [last, next])
        #expect(try history.store.load() == history.library)
    }
}

@MainActor @Test func storageCleanupRemeasuresRowsChangedByAnotherConnection() throws {
    try withOpenLibrary { history, other, original in
        let size = try #require(history.store.itemSizes()[original])
        history.limits = HistoryLimits(days: 0, unpinnedBytes: 3 * size + 100)
        let second = try #require(history.add(.text("Second")))
        // Keep the decoded clip identical, but increase its stored size.
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .xml
        let payload = try history.store.payload(original)
        let xml = try encoder.encode(payload).map { String(format: "%02x", $0) }.joined()
        let sql = "UPDATE clips SET payload=X'\(xml)' WHERE id='\(original.uuidString)'"
        try #require(sqlite3_exec(other, sql, nil, nil, nil) == SQLITE_OK)
        #expect(try history.store.payload(original) == payload)
        let last = try #require(history.add(.text("Third")))
        #expect(history.results.map(\.id) == [last, second])
        #expect(try history.store.load() == history.library)
    }
}

@MainActor @Test func failedCollectionProtectsTheLatestCopyAndPausesStackPaste() throws {
    try withOpenLibrary { history, other, id in
        let board = history.board
        history.stack.add([id])
        let block = "CREATE TRIGGER reject_insert BEFORE INSERT ON clips BEGIN SELECT RAISE(FAIL,'blocked'); END"
        try #require(sqlite3_exec(other, block, nil, nil, nil) == SQLITE_OK)
        board.clearContents()
        try #require(board.setString("Unsaved field", forType: .string))
        let version = board.changeCount
        history.poll(source: .local)
        #expect(!history.takeFromStack(nil))
        #expect(board.changeCount == version && board.string(forType: .string) == "Unsaved field")
        #expect(history.stack.state == .paused && history.stack.ids == [id])
        #expect(history.stackError != nil)
        try #require(sqlite3_exec(other, "DROP TRIGGER reject_insert", nil, nil, nil) == SQLITE_OK)
        history.stack.start()
        board.clearContents()
        try #require(board.setString("Copied again", forType: .string))
        history.poll(source: .local)
        #expect(history.stackError == nil)
        #expect(history.stack.ids.compactMap { history.library.clips[$0]?.text } == ["Example", "Copied again"])
    }
}

@MainActor @Test func failedDraftSaveKeepsTheEditsForOneRetryAndOneUndo() throws {
    try withOpenLibrary { history, other, id in
        let before = history.library
        let version = history.board.changeCount
        let draft = try history.makeDraft([id])
        draft.text = "Notes for the next edition 🌸"
        history.draft = draft
        try #require(sqlite3_exec(other, "BEGIN IMMEDIATE", nil, nil, nil) == SQLITE_OK)
        #expect(!history.saveDraft())
        #expect(history.notice == AppError.busyLibrary.message)
        #expect(history.draft === draft && history.library == before)
        try #require(sqlite3_exec(other, "ROLLBACK", nil, nil, nil) == SQLITE_OK)
        history.holdDraft()
        history.resumeDraft()
        #expect(history.saveDraft())
        #expect(history.draft == nil && history.results.first?.text == "Notes for the next edition 🌸")
        #expect(history.library.clips.count == before.clips.count + 1)
        #expect(try history.store.load() == history.library)
        history.undo()
        #expect(history.library == before && history.board.changeCount == version)
    }
}

@MainActor @Test func retrySavesTheOriginalPasteOrderWithoutSendingTheStackAgain() throws {
    try withOpenLibrary { history, other, first in
        let second = try #require(history.add(.text("Second")))
        let next = try #require(history.add(.text("Next")))
        history.stack.add([first, second])
        let before = history.library
        try #require(sqlite3_exec(other, "BEGIN IMMEDIATE", nil, nil, nil) == SQLITE_OK)
        var sends = 0
        let start = Date()
        try #require(history.takeFromStack(nil) { sends += 1; return true })
        let end = Date()
        let version = history.board.changeCount
        #expect(history.stack.state == .closed && history.library == before)
        #expect(history.notice != nil && history.unsavedCopy == nil)
        history.stack.add([next])
        history.retrySave()
        #expect(history.library == before)
        try #require(sqlite3_exec(other, "ROLLBACK", nil, nil, nil) == SQLITE_OK)
        history.show(nil)
        history.retrySave()
        let saved = try #require(history.library.clips[first]?.lastPasted)
        #expect((start...end).contains(saved))
        #expect(history.results.map(\.id) == [first, second, next])
        history.retrySave()
        #expect(history.library.clips[first]?.lastPasted == saved)
        #expect(history.board.changeCount == version && sends == 1)
        #expect(history.stack.ids == [next] && history.stack.state == .collecting)
        #expect(try history.store.load() == history.library)
    }
}

@MainActor @Test func retryAppliesTheHistoryLimitOnlyAfterThePasteOrderIsSaved() throws {
    try withOpenLibrary { history, other, id in
        let project = Project(name: "Pinned", color: 2, members: [id])
        try #require(history.change { $0.projects = [project] })
        history.prune(clear: true)
        history.limits = HistoryLimits(days: 0, count: 1)
        let previous = try #require(history.add(.text("Previous")))
        try #require(sqlite3_exec(other, "BEGIN IMMEDIATE", nil, nil, nil) == SQLITE_OK)
        try #require(history.write([id], plain: true) != nil)
        let version = history.board.changeCount
        #expect(history.results.map(\.id) == [previous])
        #expect(history.board.string(forType: .string) == "Example")
        try #require(sqlite3_exec(other, "ROLLBACK", nil, nil, nil) == SQLITE_OK)
        history.retrySave()
        #expect(history.results.map(\.id) == [id] && history.library.clips[previous] == nil)
        #expect(history.library.projects == [project] && history.board.changeCount == version)
        #expect(try history.store.load() == history.library)
    }
}

@MainActor @Test func retryCannotPromoteAnEditedItemOrOverrideANewerCopy() throws {
    try withOpenLibrary { history, other, id in
        let board = history.board
        for action in ["dismiss", "edit", "copy", "clear"] {
            try #require(sqlite3_exec(other, "BEGIN IMMEDIATE", nil, nil, nil) == SQLITE_OK)
            try #require(history.write([id], plain: true) != nil)
            try #require(history.pendingSave != nil)
            try #require(sqlite3_exec(other, "ROLLBACK", nil, nil, nil) == SQLITE_OK)
            switch action {
            case "dismiss": history.notice = nil
            case "edit": try #require(history.replace(id, with: .text("Updated item")))
            case "copy":
                board.clearContents()
                try #require(board.setString("A newer copy", forType: .string))
            default: history.prune(clear: true)
            }
            let before = history.library
            let version = board.changeCount
            history.retrySave()
            #expect(history.pendingSave == nil && history.library == before)
            #expect(board.changeCount == version && history.library.clips[id]?.lastPasted == nil)
            #expect(try history.store.load() == before)
            history.poll()
        }
    }
}

@MainActor @Test func retrySavesTheSameCopyOnceWithItsOriginalDateAndSource() throws {
    try withOpenLibrary { history, other, id in
        let board = history.board
        history.stack.add([id])
        let source = Source(name: "Other", bundleID: "example.other")
        try #require(sqlite3_exec(other, "BEGIN IMMEDIATE", nil, nil, nil) == SQLITE_OK)
        let before = Date()
        board.clearContents()
        try #require(board.setString("Unsaved field", forType: .string))
        let version = board.changeCount
        history.poll(source: .local, leaving: source)
        let after = Date()
        #expect(history.unsavedCopy != nil && history.stack.state == .paused)
        history.retrySave()
        #expect(history.unsavedCopy != nil && history.library.clips.count == 1)
        try #require(sqlite3_exec(other, "ROLLBACK", nil, nil, nil) == SQLITE_OK)
        history.poll(source: .local)
        #expect(history.library.clips.count == 1)
        history.retrySave()
        let saved = try #require(history.results.first)
        #expect(saved.source == source && saved.text == "Unsaved field")
        #expect((before...after).contains(saved.date) && history.selected == [saved.id])
        #expect(history.unsavedCopy == nil && history.stackError == nil)
        #expect(history.stack.ids == [id] && history.stack.state == .paused)
        history.retrySave()
        #expect(history.results.first == saved && history.library.clips.count == 2)
        #expect(board.changeCount == version)
        #expect(try history.store.load() == history.library)
    }
}

@MainActor @Test func retryCannotSaveANewerCopyOrCrossAPrivacyChange() throws {
    try withOpenLibrary { history, other, _ in
        let board = history.board
        let source = Source(name: "Other", bundleID: "example.other")
        for action in ["pause", "ignore", "sleep", "secure", "dismiss", "replace", "clear"] {
            try #require(sqlite3_exec(other, "BEGIN IMMEDIATE", nil, nil, nil) == SQLITE_OK)
            board.clearContents()
            try #require(board.setString("Unsaved \(action)", forType: .string))
            history.poll(source: source)
            try #require(history.unsavedCopy != nil)
            try #require(sqlite3_exec(other, "ROLLBACK", nil, nil, nil) == SQLITE_OK)
            switch action {
            case "pause": history.paused = true; history.paused = false
            case "ignore": history.excluded = [source.bundleID]; history.excluded = []
            case "sleep": history.sessionInactive = true; history.sessionInactive = false
            case "secure": history.withoutCapture {}
            case "dismiss": history.notice = nil
            case "clear": history.prune(clear: true)
            default:
                board.clearContents()
                try #require(board.setString("A newer copy", forType: .string))
            }
            let before = history.library
            let version = board.changeCount
            history.retrySave()
            #expect(history.unsavedCopy == nil && history.library == before && board.changeCount == version)
            if action == "replace" {
                history.poll(source: .local)
                #expect(history.results.first?.text == "A newer copy")
            }
        }
    }
}

@MainActor @Test func retryStopsWhenAnotherProcessChangesTheLibrary() throws {
    try withOpenLibrary { history, other, id in
        let board = history.board
        try #require(sqlite3_exec(other, "BEGIN IMMEDIATE", nil, nil, nil) == SQLITE_OK)
        board.clearContents()
        try #require(board.setString("Unsaved", forType: .string))
        history.poll()
        try #require(history.unsavedCopy != nil)
        let version = board.changeCount
        try #require(sqlite3_exec(other, "DELETE FROM clips WHERE id='\(id)'; COMMIT", nil, nil, nil) == SQLITE_OK)
        history.retrySave()
        #expect(history.notice == AppError.changedLibrary.message)
        #expect(history.unsavedCopy == nil && board.changeCount == version)
        board.clearContents()
        try #require(board.setString("A newer copy", forType: .string))
        history.poll()
        #expect(history.unsavedCopy == nil && board.string(forType: .string) == "A newer copy")
        #expect(try history.store.load().clips.isEmpty)
    }
}

@MainActor @Test func unreadableItemLeavesClipboardIntactAndCanBeRemovedWithConfirmation() throws {
    try withOpenLibrary { history, other, id in
        let board = history.board
        let good = try #require(history.add(.text("Keep"), manual: true))
        history.draft = try history.makeDraft([id])
        history.draft?.text = "Unfinished"
        history.holdDraft()
        try #require(sqlite3_exec(other, "UPDATE clips SET payload=X'001122' WHERE id='\(id.uuidString)'",
                                  nil, nil, nil) == SQLITE_OK)
        let version = board.changeCount
        #expect(history.write([good, id], plain: false) == nil)
        #expect(history.notice == AppError.damagedItem.message)
        #expect(board.changeCount == version && board.string(forType: .string) == "Before")
        #expect(!history.change { $0.delete([id]) })
        #expect(history.canUndo && history.library.clips.count == 2)
        #expect(history.heldDraft?.draft.text == "Unfinished")
        history.confirmEdit = { $0 == .permanentDeletion(1, .unreadable, discardsDraft: true) }
        #expect(history.change { $0.delete([id]) })
        #expect(history.heldDraft == nil && !history.canUndo && !history.canRedo && history.results.map(\.id) == [good])
        #expect(try history.store.load() == history.library)
        #expect(try history.capture(good).clip.text == "Keep")
    }
}

@MainActor @Test func aValidPayloadFromAnotherItemCannotReplaceTheDisplayedCopy() throws {
    try withOpenLibrary { history, other, id in
        let newer = try #require(history.add(.text("Unrelated copy"), manual: true))
        let saved = history.library
        let version = history.board.changeCount
        let sql = "UPDATE clips SET payload=(SELECT payload FROM clips WHERE id='\(newer)') WHERE id='\(id)'"
        try #require(sqlite3_exec(other, sql, nil, nil, nil) == SQLITE_OK)
        #expect(history.write([id], plain: false) == nil)
        #expect(history.notice == AppError.damagedItem.message)
        #expect(throws: AppError.damagedItem) { try history.dragItems([newer, id], at: .zero) }
        #expect(throws: AppError.damagedItem) { try history.makeDraft([id]) }
        #expect(!history.replace(id, with: .text("Edit")))
        #expect(history.board.changeCount == version && history.board.string(forType: .string) == "Before")
        #expect(history.library == saved && history.canUndo)
        #expect(try history.capture(newer).clip.text == "Unrelated copy")
    }
}

@MainActor @Test func failedDraftSaveKeepsTheEditsAndClipboardForRetry() throws {
    try withOpenLibrary { history, other, id in
        let before = history.library
        let version = history.board.changeCount
        history.draft = try history.makeDraft([id])
        history.draft?.text = "Review copy"
        try #require(sqlite3_exec(other, "BEGIN IMMEDIATE", nil, nil, nil) == SQLITE_OK)
        #expect(!history.saveDraft())
        #expect(history.draft?.text == "Review copy" && history.library == before && history.notice != nil)
        try #require(sqlite3_exec(other, "ROLLBACK", nil, nil, nil) == SQLITE_OK)
        #expect(history.saveDraft() && history.notice == nil)
        #expect(history.results.first?.text == "Review copy")
        history.draft = try history.makeDraft([id])
        try #require(sqlite3_exec(other, "UPDATE clips SET payload=X'001122' WHERE id='\(id.uuidString)'",
                                  nil, nil, nil) == SQLITE_OK)
        #expect(!history.saveDraft())
        #expect(history.draft?.text == "Example" && history.notice == AppError.damagedItem.message)
        #expect(history.board.changeCount == version)
    }
}

@MainActor @Test func aProjectDropRequiresAllItemsAndASuccessfulSave() throws {
    try withOpenLibrary { history, other, id in
        let project = Project(name: "Book", color: 2, members: [id])
        let a = try #require(history.add(.text("First")))
        let b = try #require(history.add(.text("Second")))
        history.change { $0.projects = [project] }
        let before = history.library
        let version = history.board.changeCount
        try #require(sqlite3_exec(other, "BEGIN IMMEDIATE", nil, nil, nil) == SQLITE_OK)
        #expect(!history.dropIntoProject([a, b], project: project.id, before: id))
        #expect(history.notice != nil && history.library == before)
        try #require(sqlite3_exec(other, "ROLLBACK", nil, nil, nil) == SQLITE_OK)
        #expect(!history.dropIntoProject([a, UUID()], project: project.id, before: id))
        #expect(!history.dropIntoProject([a, b], project: project.id, before: UUID()))
        #expect(!history.dropIntoProject([a, b], project: UUID(), before: nil))
        #expect(history.library == before)
        #expect(history.dropIntoProject([a, b], project: project.id, before: id))
        #expect(history.library.projects.first?.members == [a, b, id])
        history.undo()
        #expect(history.library == before && history.board.changeCount == version)
        #expect(try history.store.load() == before)
    }
}

@MainActor @Test func failedCleanupDoesNotPersistLimitsOrLoseUndo() throws {
    try withOpenLibrary { history, other, _ in
        let defaults = history.defaults
        history.add(.text("New"), manual: true)
        let before = history.library
        try #require(sqlite3_exec(other, "BEGIN IMMEDIATE", nil, nil, nil) == SQLITE_OK)
        let applied = history.clean(.limits(HistoryLimits(days: 7, count: 1))) { _ in true }
        try #require(sqlite3_exec(other, "ROLLBACK", nil, nil, nil) == SQLITE_OK)
        #expect(!applied && history.canUndo && history.limits == HistoryLimits())
        #expect(history.library == before && history.notice != nil)
        #expect(try history.store.load() == before)
        #expect(defaults.object(forKey: "days") == nil && defaults.object(forKey: "historyLimit") == nil)
    }
}

@MainActor @Test func failedIndexRemovalKeepsSearchAndUndoAvailableForRetry() throws {
    try withOpenLibrary { history, other, _ in
        let pdf = try pdfCapture(["Orchid"])
        let id = try #require(history.add(pdf))
        history.change { $0.clips[id]?.recognizedText = "Orchid" }
        let before = history.library
        try #require(sqlite3_exec(other, "BEGIN IMMEDIATE", nil, nil, nil) == SQLITE_OK)
        #expect(!history.clearIndex { $0 == 1 })
        try #require(sqlite3_exec(other, "ROLLBACK", nil, nil, nil) == SQLITE_OK)
        history.filter.query = "orchid"
        #expect(history.library == before && history.canUndo && history.results.map(\.id) == [id])
        #expect(try history.store.load() == before)
        #expect(history.notice != nil && history.clearIndex { $0 == 1 })
        #expect(history.notice == nil && !history.canUndo && history.results.isEmpty)
        #expect(try history.store.load() == history.library)
        #expect(try history.capture(id).payload == pdf.payload)
    }
}

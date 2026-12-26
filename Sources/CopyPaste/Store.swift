import Foundation
import os
import SQLite3

struct AppError: LocalizedError, Equatable {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }

    static let damagedItem = AppError("CopyPaste cannot read this item. Copy it again from the original app.")
    static let damagedLibrary = AppError("The clipboard library is damaged. No items were loaded.")
    static let changedLibrary = AppError("Another copy of CopyPaste changed the library. Reopen CopyPaste to load the latest changes.")
    static let busyLibrary = AppError("The clipboard library is busy. Try again in a moment.")
    static let diskFull = AppError("Free some space on this Mac to save clipboard items.")
}

// A single connection keeps background reads out of partially written transactions.
// Only the database work holds the lock. Decode and verify clipboard bytes after releasing it.
final class Store: Sendable {
    private let connection: OSAllocatedUnfairLock<LibraryDatabase>

    static func local() throws -> Store {
        let root = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                               appropriateFor: nil, create: true)
        return try Store(directory: root.appendingPathComponent("CopyPaste", isDirectory: true))
    }

    init(directory: URL) throws {
        connection = OSAllocatedUnfairLock(uncheckedState: try LibraryDatabase(directory: directory))
    }

    struct Usage {
        let fileBytes: Int64
        let reusableBytes: Int64
        let incremental: Bool
    }

    func usage() throws -> Usage {
        try connection.withLock { try $0.usage() }
    }

    func itemSizes(atLeast minimum: CleanupFilter.Size? = nil) throws -> [UUID: Int64] {
        try connection.withLock { try $0.itemSizes(atLeast: minimum) }
    }

    func reclaimSpace() async throws -> Usage {
        try connection.withLock { try $0.reclaimSpace() }
    }

    func load() throws -> Library {
        try connection.withLock { try $0.load() }
    }

    // A readable property list may still belong to a different copy.
    func payload(for clip: Clip) throws -> Payload {
        let value = try payload(clip.id)
        guard value.fingerprint == clip.fingerprint else { throw AppError.damagedItem }
        return value
    }

    func payload(_ id: UUID) throws -> Payload {
        let data = try connection.withLock { try $0.payloadData(id) }
        guard let payload = try? PropertyListDecoder().decode(Payload.self, from: data),
              payload.hasFormats else { throw AppError.damagedItem }
        return payload
    }

    @discardableResult
    func save(from previous: Library, to next: Library, payloads: [UUID: Payload] = [:],
              changedIDs: Set<UUID>? = nil, storageTarget: StorageTarget? = nil) throws -> Set<UUID> {
        try connection.withLock {
            try $0.save(from: previous, to: next, payloads: payloads, changedIDs: changedIDs, storageTarget: storageTarget)
        }
    }
}

private final class LibraryDatabase {
    private let db: OpaquePointer
    private let decoder = PropertyListDecoder()
    private let encoder = PropertyListEncoder()
    private var loadedVersion: Int64?
    // Only track row sizes once automatic cleanup needs them. Invalidate
    // on reload, rollback or any change made by another connection.
    private var storedSizes: [UUID: Int64]?
    private var statements: [String: OpaquePointer] = [:]

    init(directory: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true,
                               attributes: [.posixPermissions: 0o700])
        var folder = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
        let url = directory.appendingPathComponent("Library.sqlite")
        let isNew = !fm.fileExists(atPath: url.path)
        var handle: OpaquePointer?
        guard sqlite3_open(url.path, &handle) == SQLITE_OK, let handle else {
            sqlite3_close(handle)
            throw AppError("Cannot open the local library.")
        }
        db = handle
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        // This only takes effect before the first table is created. Existing
        // libraries can opt in when the user asks to reclaim space.
        if isNew { try execute("PRAGMA auto_vacuum=INCREMENTAL") }
        try execute("""
            PRAGMA secure_delete=ON;
            PRAGMA temp_store=MEMORY;
            CREATE TABLE IF NOT EXISTS clips(id TEXT PRIMARY KEY, metadata BLOB NOT NULL, payload BLOB NOT NULL);
            CREATE TABLE IF NOT EXISTS projects(id INTEGER PRIMARY KEY, list BLOB NOT NULL);
            """)
    }

    deinit {
        for statement in statements.values { sqlite3_finalize(statement) }
        sqlite3_close(db)
    }

    func usage() throws -> Store.Usage {
        var result: Store.Usage?
        try run("""
            SELECT page_size * page_count, page_size * freelist_count, auto_vacuum
            FROM pragma_page_size, pragma_page_count, pragma_freelist_count, pragma_auto_vacuum
            """) { row in
            result = Store.Usage(fileBytes: sqlite3_column_int64(row, 0), reusableBytes: sqlite3_column_int64(row, 1),
                                 incremental: sqlite3_column_int(row, 2) == 2)
        }
        guard let result else { throw failure }
        return result
    }

    func itemSizes(atLeast minimum: CleanupFilter.Size? = nil) throws -> [UUID: Int64] {
        // SQLite can measure a BLOB without loading its contents.
        var sizes: [UUID: Int64] = [:]
        try run("""
            SELECT id, length(payload) + length(metadata) FROM clips
            WHERE length(payload) + length(metadata) >= \(minimum?.rawValue ?? 0)
            """) { row in
            guard let text = sqlite3_column_text(row, 0), sqlite3_column_bytes(row, 0) == 36,
                  let id = UUID(uuidString: String(cString: text)) else { throw AppError.damagedLibrary }
            sizes[id] = sqlite3_column_int64(row, 1)
        }
        return sizes
    }

    private func sizesForCleanup() throws -> [UUID: Int64] {
        if let storedSizes { return storedSizes }
        let sizes = try itemSizes()
        storedSizes = sizes
        return sizes
    }

    func reclaimSpace() throws -> Store.Usage {
        try Task.checkCancellation()
        let before = try usage()
        guard before.reusableBytes > 0 else { return before }
        do {
            if before.incremental {
                try reclaim("PRAGMA incremental_vacuum", checkEvery: 100)
            } else {
                // SQLite must rebuild older libraries once. Allow the temporary
                // copy to spill to disk, then restore the normal connection setting.
                try execute("PRAGMA temp_store=FILE")
                let result = Result { try reclaim("PRAGMA auto_vacuum=INCREMENTAL; VACUUM", checkEvery: 1) }
                try execute("PRAGMA temp_store=MEMORY")
                try result.get()
            }
        } catch is CancellationError {
            // SQLite can report the interrupt after the file already shrank.
            let current = try usage()
            guard current.fileBytes < before.fileBytes else { throw CancellationError() }
            return current
        }
        return try usage()
    }

    private func reclaim(_ sql: String, checkEvery instructions: Int32) throws {
        // A handful of SQLite instructions can move a multi-megabyte image.
        sqlite3_progress_handler(db, instructions, { _ in Task.isCancelled ? 1 : 0 }, nil)
        defer { sqlite3_progress_handler(db, 0, nil, nil) }
        do { try execute(sql) }
        catch {
            try Task.checkCancellation()
            throw error
        }
    }

    private var failure: AppError {
        switch sqlite3_errcode(db) {
        case SQLITE_BUSY, SQLITE_LOCKED: return .busyLibrary
        case SQLITE_FULL: return .diskFull
        case SQLITE_READONLY, SQLITE_PERM: return AppError("CopyPaste needs permission to write to its library.")
        case SQLITE_CORRUPT, SQLITE_NOTADB: return .damagedLibrary
        default: return AppError("CopyPaste could not access the clipboard library. Try reopening the app.")
        }
    }

    private func execute(_ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw failure }
    }

    // These are fixed statements on a single, serialized connection.
    private func prepare(_ sql: String) throws -> OpaquePointer {
        if let statement = statements[sql] { return statement }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { throw failure }
        statements[sql] = statement
        return statement
    }

    private func run(_ sql: String, id: UUID? = nil, values: [Data] = [],
                     row: ((OpaquePointer) throws -> Void)? = nil) throws {
        let statement = try prepare(sql)
        defer {
            sqlite3_reset(statement)
            sqlite3_clear_bindings(statement)
        }
        let copy = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        if let id {
            guard sqlite3_bind_text(statement, 1, id.uuidString, -1, copy) == SQLITE_OK else { throw failure }
        }
        for (i, data) in values.enumerated() {
            let status = data.withUnsafeBytes {
                sqlite3_bind_blob64(statement, Int32(i + (id == nil ? 1 : 2)), $0.baseAddress, UInt64($0.count), copy)
            }
            guard status == SQLITE_OK else { throw failure }
        }
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_DONE: return
            case SQLITE_ROW: try row?(statement)
            default: throw failure
            }
        }
    }

    private func data(_ row: OpaquePointer, failure: AppError) throws -> Data {
        guard let bytes = sqlite3_column_blob(row, 0) else { throw failure }
        return Data(bytes: bytes, count: Int(sqlite3_column_bytes(row, 0)))
    }

    private func decode<T: Decodable>(_ row: OpaquePointer) throws -> T {
        let data = try data(row, failure: .damagedLibrary)
        guard let value = try? decoder.decode(T.self, from: data) else { throw AppError.damagedLibrary }
        return value
    }

    // SQLite changes this value when a different connection commits a write.
    private func dataVersion() throws -> Int64 {
        var value: Int64?
        try run("PRAGMA data_version") { value = sqlite3_column_int64($0, 0) }
        guard let value else { throw failure }
        return value
    }

    func load() throws -> Library {
        let version = try dataVersion()
        let library = try readLibrary()
        guard try dataVersion() == version else { throw AppError.changedLibrary }
        storedSizes = nil
        loadedVersion = version
        return library
    }

    // Keep SQLite reads on this connection. Decode bounded batches of
    // metadata in parallel before adding them to the new library.
    private typealias ClipRow = (id: String, data: Data)

    private func decodeClips(_ rows: [ClipRow]) throws -> [Clip] {
        let clips = OSAllocatedUnfairLock(initialState: [Clip]())
        let groupSize = 64
        DispatchQueue.concurrentPerform(iterations: (rows.count + groupSize - 1) / groupSize) { index in
            var group: [Clip] = []
            let decoder = PropertyListDecoder()
            for row in rows.dropFirst(index * groupSize).prefix(groupSize) {
                guard let clip = try? decoder.decode(Clip.self, from: row.data),
                      clip.id.uuidString == row.id else { return }
                group.append(clip)
            }
            clips.withLock { [group] in $0.append(contentsOf: group) }
        }
        let decoded = clips.withLock { $0 }
        guard decoded.count == rows.count else { throw AppError.damagedLibrary }
        return decoded
    }

    private func readLibrary() throws -> Library {
        var library = Library()
        var rows: [ClipRow] = []
        var bytes = 0
        func flush() throws {
            guard !rows.isEmpty else { return }
            for clip in try decodeClips(rows) { library.clips[clip.id] = clip }
            rows.removeAll(keepingCapacity: true)
            bytes = 0
        }
        try run("SELECT metadata, id FROM clips") { row in
            guard let id = sqlite3_column_text(row, 1), sqlite3_column_bytes(row, 1) == 36 else {
                throw AppError.damagedLibrary
            }
            let data = try self.data(row, failure: .damagedLibrary)
            rows.append((String(cString: id), data))
            bytes += data.count
            if rows.count == 1_024 || bytes >= 4 * 1_024 * 1_024 { try flush() }
        }
        try flush()
        try run("SELECT list, id FROM projects") { row in
            // The complete project list is stored in row 1. Never choose between
            // competing lists or load ambiguous rows into the shelf.
            guard sqlite3_column_int64(row, 1) == 1 else { throw AppError.damagedLibrary }
            let projects: [Project] = try self.decode(row)
            var ids = Set<UUID>()
            for project in projects {
                guard ids.insert(project.id).inserted,
                      Set(project.members).count == project.members.count,
                      project.members.allSatisfy({ library.clips[$0] != nil }) else {
                    throw AppError.damagedLibrary
                }
            }
            library.projects = projects
        }
        return library
    }

    func payloadData(_ id: UUID) throws -> Data {
        var result: Data?
        try run("SELECT payload FROM clips WHERE id=?", id: id) {
            result = try self.data($0, failure: .damagedItem)
        }
        guard let result else { throw AppError("The item is no longer available.") }
        return result
    }

    // A longer metadata field can make SQLite rewrite the entire payload.
    // Reserve room for a paste date and a short label on large items. Earlier
    // versions ignore the extra keys and can still read the complete clip.
    private struct PaddedClip: Encodable {
        static let minimumBytes = 256 * 1024
        let clip: Clip
        var space = 512
        private enum Field: String, CodingKey { case reserve, dateBuffer }

        func encode(to encoder: Encoder) throws {
            var fields = encoder.container(keyedBy: Field.self)
            // Match the key and value sizes of lastPasted before the text so
            // the first paste usually leaves the text at the same offset.
            if clip.lastPasted == nil { try fields.encode(Data(count: 8), forKey: .dateBuffer) }
            try clip.encode(to: encoder)
            try fields.encode(Data(count: space), forKey: .reserve)
        }
    }

    private func metadata(for clip: Clip, payloadBytes: Int, matching length: Int? = nil) throws -> Data {
        guard payloadBytes >= PaddedClip.minimumBytes ||
              clip.text.utf8.count + clip.recognizedText.utf8.count >= PaddedClip.minimumBytes else {
            return try encoder.encode(clip)
        }
        var row = PaddedClip(clip: clip)
        let original = try encoder.encode(row)
        guard let length, length != original.count else { return original }
        row.space += length - original.count
        if row.space < 0 {
            // Older versions saved rows without reserved space.
            let plain = try encoder.encode(clip)
            return plain.count == length ? plain : original
        }
        guard row.space <= 1024 else { return original }
        let adjusted = try encoder.encode(row)
        return adjusted.count == length ? adjusted : original
    }

    // Encode small clips in parallel for bulk edits. SQLite still writes
    // every row in the same transaction.
    private func prepareMetadata(_ ids: ArraySlice<UUID>, in library: Library) throws -> [UUID: Data] {
        let prepared = OSAllocatedUnfairLock(initialState: [UUID: Result<Data, Error>](minimumCapacity: ids.count))
        DispatchQueue.concurrentPerform(iterations: ids.count) { offset in
            let id = ids[ids.startIndex + offset]
            guard let clip = library.clips[id] else { return }
            // Limit the input to 4 KiB per item. Large clips use the normal path.
            let body = clip.text.utf8.count + clip.recognizedText.utf8.count + clip.title.utf8.count
            let source = clip.source.name.utf8.count + clip.source.bundleID.utf8.count
            guard body + source + clip.detail.utf8.count + clip.fingerprint.count <= 4_096 else { return }
            let result = Result { try PropertyListEncoder().encode(clip) }
            prepared.withLock { $0[id] = result }
        }
        return try prepared.withLock { try $0.mapValues { try $0.get() } }
    }

    private func updateMetadata(_ clip: Clip, prepared: Data? = nil) throws -> Int64 {
        var stored: (id: Int64, payloadBytes: Int, length: Int)?
        try run("SELECT rowid, length(payload), length(metadata) FROM clips WHERE id=?", id: clip.id) { row in
            stored = (sqlite3_column_int64(row, 0), Int(sqlite3_column_int64(row, 1)), Int(sqlite3_column_int64(row, 2)))
        }
        guard let stored else { throw AppError("Could not update clipboard item.") }
        let data: Data
        if let prepared, stored.payloadBytes < PaddedClip.minimumBytes {
            data = prepared
        } else {
            data = try metadata(for: clip, payloadBytes: stored.payloadBytes, matching: stored.length)
        }
        let size = Int64(stored.payloadBytes + data.count)
        if max(stored.payloadBytes, data.count) >= PaddedClip.minimumBytes, data.count == stored.length {
            // Write the metadata column in place, without reading the attachment.
            var handle: OpaquePointer?
            guard sqlite3_blob_open(db, "main", "clips", "metadata", stored.id, 1, &handle) == SQLITE_OK,
                  let handle else { throw failure }
            let result = writeMetadata(data, to: handle)
            let error = result == SQLITE_OK ? nil : failure
            let closed = sqlite3_blob_close(handle)
            if let error { throw error }
            guard closed == SQLITE_OK else { throw failure }
            return size
        }
        try run("UPDATE clips SET metadata=?2 WHERE id=?1", id: clip.id, values: [data])
        guard sqlite3_changes(db) == 1 else { throw AppError("Could not update clipboard item.") }
        return size
    }

    // A clip description can hold a whole document. Compare the encoded bytes
    // so only changed blocks enter SQLite's journal. No assumptions about the
    // property list layout are needed for correctness.
    private func writeMetadata(_ data: Data, to handle: OpaquePointer) -> Int32 {
        let count = sqlite3_blob_bytes(handle)
        guard Int(count) == data.count else { return SQLITE_MISMATCH }
        let block = 64 * 1024
        if data.count <= block {
            return data.withUnsafeBytes { sqlite3_blob_write(handle, $0.baseAddress, count, 0) }
        }
        var previous = [UInt8](repeating: 0, count: block)
        return data.withUnsafeBytes { bytes in
            guard let start = bytes.baseAddress else { return SQLITE_ERROR }
            for offset in stride(from: 0, to: data.count, by: block) {
                let length = min(block, data.count - offset)
                let read = sqlite3_blob_read(handle, &previous, Int32(length), Int32(offset))
                guard read == SQLITE_OK else { return read }
                let next = start.advanced(by: offset)
                guard memcmp(previous, next, length) != 0 else { continue }
                let result = sqlite3_blob_write(handle, next, Int32(length), Int32(offset))
                guard result == SQLITE_OK else { return result }
            }
            return SQLITE_OK
        }
    }

    private func write(_ clip: Clip, replacing previous: Clip?, payload: Payload?, prepared: Data?) throws -> Int64 {
        guard let payload else {
            guard previous != nil else { throw AppError("Missing clipboard data.") }
            return try updateMetadata(clip, prepared: prepared)
        }
        guard payload.hasFormats else { throw AppError.damagedItem }
        if previous?.fingerprint == clip.fingerprint, payload.size >= PaddedClip.minimumBytes {
            // Recopying an attachment often changes only its date and source.
            // Compare the actual formats because the fingerprint ignores their
            // order. If the stored copy is unreadable, replace it with this one.
            var stored: Payload?
            try run("SELECT payload FROM clips WHERE id=?", id: clip.id) { stored = try? self.decode($0) }
            if stored == payload { return try updateMetadata(clip) }
        }
        let data = try encoder.encode(payload)
        let metadata = try metadata(for: clip, payloadBytes: data.count)
        try run("INSERT OR REPLACE INTO clips VALUES (?, ?, ?)", id: clip.id, values: [metadata, data])
        return Int64(metadata.count + data.count)
    }

    private func delete(_ id: UUID) throws {
        try run("DELETE FROM clips WHERE id=?", id: id)
        storedSizes?[id] = nil
    }

    // Captures, pastes and recognition already know which clips they touched.
    func save(from previous: Library, to next: Library, payloads: [UUID: Payload],
              changedIDs: Set<UUID>?, storageTarget: StorageTarget?) throws -> Set<UUID> {
        let changed = changedIDs ?? next.changedClipIDs(since: previous)
        try execute("BEGIN IMMEDIATE")
        do {
            // Check after taking the write lock. Usually no other process has
            // written anything, so the existing library stays in memory.
            let version = try dataVersion()
            if loadedVersion != version {
                storedSizes = nil
                guard try readLibrary() == previous else { throw AppError.changedLibrary }
            }
            if previous.projects != next.projects {
                try run("INSERT OR REPLACE INTO projects VALUES (1, ?)", values: [encoder.encode(next.projects)])
            }
            let ids = Array(changed.union(payloads.keys))
            let batchSize = 1_024
            var prepared: [UUID: Data] = [:]
            for (index, id) in ids.enumerated() {
                if ids.count >= batchSize && payloads.isEmpty && index.isMultiple(of: batchSize) {
                    prepared = try prepareMetadata(ids[index...].prefix(batchSize), in: next)
                }
                guard let clip = next.clips[id] else {
                    try delete(id)
                    continue
                }
                guard clip.id == id else { throw AppError.damagedItem }
                let size = try write(clip, replacing: previous.clips[id], payload: payloads[id], prepared: prepared[id])
                storedSizes?[id] = size
            }
            // Count the actual stored formats and metadata. If removing an old
            // item fails, roll back the capture in the same transaction.
            var expired = Set<UUID>()
            if let storageTarget, try usage().fileBytes > storageTarget.bytes {
                expired = try storageTarget.excess(in: next, sizes: sizesForCleanup())
                for id in expired { try delete(id) }
            }
            try execute("COMMIT")
            loadedVersion = version
            return expired
        } catch {
            storedSizes = nil
            try? execute("ROLLBACK")
            throw error as? AppError ?? AppError("Could not save your clipboard changes.")
        }
    }
}

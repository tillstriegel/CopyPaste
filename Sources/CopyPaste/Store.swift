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

    func save(from previous: Library, to next: Library, payloads: [UUID: Payload] = [:],
              changedIDs: Set<UUID>? = nil) throws {
        try connection.withLock {
            try $0.save(from: previous, to: next, payloads: payloads, changedIDs: changedIDs)
        }
    }
}

private final class LibraryDatabase {
    private let db: OpaquePointer
    private let decoder = PropertyListDecoder()
    private let encoder = PropertyListEncoder()
    private var loadedVersion: Int64?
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
        case SQLITE_BUSY, SQLITE_LOCKED: return AppError("The clipboard library is busy. Try again in a moment.")
        case SQLITE_FULL: return AppError("Free some space on this Mac to save clipboard items.")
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
        loadedVersion = version
        return library
    }

    private func readLibrary() throws -> Library {
        var library = Library()
        try run("SELECT metadata, id FROM clips") { row in
            let clip: Clip = try self.decode(row)
            guard let id = sqlite3_column_text(row, 1), sqlite3_column_bytes(row, 1) == 36,
                  String(cString: id) == clip.id.uuidString else {
                throw AppError.damagedLibrary
            }
            library.clips[clip.id] = clip
        }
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

    // Captures, pastes and recognition already know which clips they touched.
    func save(from previous: Library, to next: Library, payloads: [UUID: Payload],
              changedIDs: Set<UUID>?) throws {
        let changed = changedIDs ?? next.changedClipIDs(since: previous)
        try execute("BEGIN IMMEDIATE")
        do {
            // Check after taking the write lock. Usually no other process has
            // written anything, so the existing library stays in memory.
            let version = try dataVersion()
            if loadedVersion != version {
                guard try readLibrary() == previous else { throw AppError.changedLibrary }
            }
            if previous.projects != next.projects {
                try run("INSERT OR REPLACE INTO projects VALUES (1, ?)", values: [encoder.encode(next.projects)])
            }
            for id in changed.union(payloads.keys) {
                guard let clip = next.clips[id] else {
                    try run("DELETE FROM clips WHERE id=?", id: id)
                    continue
                }
                let metadata = try encoder.encode(clip)
                if let payload = payloads[id] {
                    guard payload.hasFormats else { throw AppError.damagedItem }
                    try run("INSERT OR REPLACE INTO clips VALUES (?, ?, ?)", id: id,
                            values: [metadata, encoder.encode(payload)])
                } else {
                    guard previous.clips[id] != nil else { throw AppError("Missing clipboard data.") }
                    try run("UPDATE clips SET metadata=?2 WHERE id=?1", id: id, values: [metadata])
                    guard sqlite3_changes(db) == 1 else { throw AppError("Could not update clipboard item.") }
                }
            }
            try execute("COMMIT")
            loadedVersion = version
        } catch {
            try? execute("ROLLBACK")
            throw error as? AppError ?? AppError("Could not save your clipboard changes.")
        }
    }
}

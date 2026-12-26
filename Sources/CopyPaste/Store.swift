import Foundation
import SQLite3

struct AppError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

// Used on the main thread. Load only searchable metadata at startup.
final class Store {
    private let db: OpaquePointer
    private let decoder = PropertyListDecoder()
    private let encoder = PropertyListEncoder()

    static func local() throws -> Store {
        let root = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                               appropriateFor: nil, create: true)
        return try Store(directory: root.appendingPathComponent("CopyPaste", isDirectory: true))
    }

    init(directory: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true,
                               attributes: [.posixPermissions: 0o700])
        var folder = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
        let url = directory.appendingPathComponent("Library.sqlite")
        var handle: OpaquePointer?
        guard sqlite3_open(url.path, &handle) == SQLITE_OK, let handle else {
            sqlite3_close(handle)
            throw AppError("Cannot open the local library.")
        }
        db = handle
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        try execute("""
            PRAGMA secure_delete=ON;
            PRAGMA temp_store=MEMORY;
            CREATE TABLE IF NOT EXISTS clips(id TEXT PRIMARY KEY, metadata BLOB NOT NULL, payload BLOB NOT NULL);
            CREATE TABLE IF NOT EXISTS projects(id INTEGER PRIMARY KEY, list BLOB NOT NULL);
            """)
    }

    deinit { sqlite3_close(db) }

    private var failure: AppError { AppError(String(cString: sqlite3_errmsg(db))) }

    private func execute(_ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw failure }
    }

    private func run(_ sql: String, id: UUID? = nil, values: [Data] = [],
                     row: ((Data) throws -> Void)? = nil) throws {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { throw failure }
        defer { sqlite3_finalize(statement) }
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
            case SQLITE_ROW:
                guard let bytes = sqlite3_column_blob(statement, 0) else { throw failure }
                try row?(Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, 0))))
            default: throw failure
            }
        }
    }

    func load() throws -> Library {
        var library = Library()
        try run("SELECT metadata FROM clips") { data in
            let clip = try self.decoder.decode(Clip.self, from: data)
            library.clips[clip.id] = clip
        }
        try run("SELECT list FROM projects") { data in
            library.projects = try self.decoder.decode([Project].self, from: data)
        }
        return library
    }

    func payload(_ id: UUID) throws -> Payload {
        var result: Payload?
        try run("SELECT payload FROM clips WHERE id=?", id: id) {
            result = try self.decoder.decode(Payload.self, from: $0)
        }
        guard let result else { throw AppError("The item is no longer available.") }
        return result
    }

    // Captures, pastes and recognition already know which clips they touched.
    func save(from previous: Library, to next: Library, payloads: [UUID: Payload] = [:],
              changedIDs: Set<UUID>? = nil) throws {
        let changed = changedIDs ?? next.changedClipIDs(since: previous)
        try execute("BEGIN IMMEDIATE")
        do {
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
                    try run("INSERT OR REPLACE INTO clips VALUES (?, ?, ?)", id: id,
                            values: [metadata, encoder.encode(payload)])
                } else {
                    guard previous.clips[id] != nil else { throw AppError("Missing clipboard data.") }
                    try run("UPDATE clips SET metadata=?2 WHERE id=?1", id: id, values: [metadata])
                    guard sqlite3_changes(db) == 1 else { throw AppError("Could not update clipboard item.") }
                }
            }
            try execute("COMMIT")
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }
}

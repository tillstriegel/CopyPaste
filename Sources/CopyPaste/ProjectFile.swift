import Foundation

// The file contains just one ordered project. Never encode a Clip here. The app
// that made the copy, usage dates, identifiers and search indexes stay on this Mac.
struct ProjectFile {
    static let fileExtension = "copypasteproject"
    private static let maximumLabelBytes = 4096
    private static let invalid = AppError("Could not read the project. Choose a valid CopyPaste project file.")
    private static let tooLarge = AppError("A project file can hold up to 10,000 items and 64 MiB. Split this project into smaller projects.")
    private static let cannotWrite = AppError("Could not save the project file. Check the folder and available space.")

    private struct Archive: Codable {
        let version: Int
        let name: String
        let color: Int
        let items: [Item]
    }

    private struct Item: Codable {
        let title: String
        let fingerprint: Data
        let payload: Payload
    }

    let name: String
    let color: Int
    let captures: [Capture]

    static func canReview(_ url: URL) -> Bool {
        url.isLocalFileReference && url.pathExtension.lowercased() == fileExtension && validLabel(url.lastPathComponent)
    }

    private static func validLabel(_ value: String) -> Bool {
        value.utf8.count <= maximumLabelBytes && !value.unicodeScalars.contains {
            $0.properties.generalCategory == .control || $0.properties.isBidiControl || CharacterSet.newlines.contains($0)
        }
    }

    static func export(_ id: UUID, in library: Library, store: Store, to url: URL, password: String? = nil) async throws {
        guard let project = library.projects.first(where: { $0.id == id }) else {
            throw AppError("This project is no longer available.")
        }
        guard project.members.count <= 10_000 else { throw tooLarge }
        guard validLabel(project.name), !project.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              project.members.allSatisfy({ validLabel(library.clips[$0]?.title ?? "") }) else {
            throw AppError("Use short, single-line names for the project and its items before exporting.")
        }
        var remaining = Capture.maximumBytes
        let items = try project.members.map { id in
            try autoreleasepool {
                guard let clip = library.clips[id] else { throw AppError.damagedItem }
                let payload = try store.payload(for: clip)
                remaining -= payload.size
                guard remaining >= 0 else { throw tooLarge }
                guard Capture.canTransfer(payload) else {
                    throw AppError("One or more items cannot be exported. No file was saved.")
                }
                return Item(title: clip.title, fingerprint: clip.fingerprint, payload: payload)
            }
        }
        let archive = Archive(version: 1, name: project.name, color: project.color, items: items)
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        guard let data = try? encoder.encode(archive) else { throw cannotWrite }
        guard data.count <= Capture.maximumBytes else { throw tooLarge }
        try write(data, to: url, password: password)
    }

    // Set permissions before making the file visible. A failed export must
    // leave an older file at the chosen destination intact.
    private static func write(_ data: Data, to url: URL, password: String?) throws {
        guard url.isLocalFileReference, url.pathExtension.lowercased() == fileExtension else { throw cannotWrite }
        let files = FileManager.default
        do {
            let folder = try files.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                       appropriateFor: url, create: true)
            defer { try? files.removeItem(at: folder) }
            let temporary = folder.appendingPathComponent("Project")
            if let password {
                try ProjectProtection.write(data, to: temporary, password: password)
                guard let size = try files.attributesOfItem(atPath: temporary.path)[.size] as? Int else { throw cannotWrite }
                guard size <= Capture.maximumBytes else { throw tooLarge }
            } else {
                try data.write(to: temporary)
            }
            try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: temporary.path)
            if files.fileExists(atPath: url.path) {
                guard try files.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType == .typeRegular else { throw cannotWrite }
                _ = try files.replaceItemAt(url, withItemAt: temporary, options: .usingNewMetadataOnly)
            } else {
                try files.moveItem(at: temporary, to: url)
            }
        } catch { throw error as? AppError ?? cannotWrite }
    }

    private static func readData(from url: URL, password: String?) throws -> Data {
        guard url.isLocalFileReference, url.pathExtension.lowercased() == fileExtension,
              let info = try? FileManager.default.attributesOfItem(atPath: url.path),
              info[.type] as? FileAttributeType == .typeRegular, let size = info[.size] as? Int else { throw invalid }
        guard size <= Capture.maximumBytes else { throw tooLarge }
        guard let file = try? FileHandle(forReadingFrom: url) else { throw invalid }
        defer { try? file.close() }
        guard let header = try? file.read(upToCount: 4), (try? file.seek(toOffset: 0)) != nil else { throw invalid }
        if header == Data("AEA1".utf8) {
            guard let password else { throw ProjectProtection.passwordRequired }
            return try ProjectProtection.read(file, size: size, password: password)
        }
        guard password == nil, let data = try? file.read(upToCount: size + 1), data.count == size else { throw invalid }
        return data
    }

    static func read(from url: URL, password: String? = nil) async throws -> ProjectFile {
        let data = try readData(from: url, password: password)
        guard data.starts(with: "bplist00".utf8),
              let archive = try? PropertyListDecoder().decode(Archive.self, from: data) else { throw invalid }
        guard archive.version == 1 else { throw AppError("This version of CopyPaste cannot open this project file.") }
        guard validLabel(archive.name), !archive.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw invalid }
        guard archive.items.count <= 10_000 else { throw tooLarge }
        var remaining = Capture.maximumBytes
        let captures = try archive.items.map { item in
            try autoreleasepool {
                remaining -= item.payload.size
                guard remaining >= 0 else { throw tooLarge }
                guard validLabel(item.title), Capture.canTransfer(item.payload) else { throw invalid }
                let capture = Capture.describe(item.payload, source: .local)
                guard capture.clip.fingerprint == item.fingerprint else { throw invalid }
                var clip = capture.clip
                clip.title = item.title
                clip.inHistory = false
                return Capture(clip: clip, payload: item.payload)
            }
        }
        return ProjectFile(name: archive.name, color: archive.color, captures: captures)
    }

    func availableName(in projects: [Project]) -> String {
        let existing = Set(projects.map { $0.name.lowercased() })
        var candidate = name
        var base = name
        var number = 2
        while existing.contains(candidate.lowercased()) {
            let suffix = " (\(number))"
            // Leave room for the number so this copy can be exported again.
            while base.utf8.count + suffix.utf8.count > Self.maximumLabelBytes { base.removeLast() }
            candidate = (base.isEmpty ? "Project" : base) + suffix
            number += 1
        }
        return candidate
    }
}

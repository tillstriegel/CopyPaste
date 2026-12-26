import Foundation
import CryptoKit

enum Kind: String, Codable, CaseIterable {
    case text = "Text", rich = "Rich Text", link = "Link", image = "Image"
    case file = "File", pdf = "PDF", color = "Color", other = "Other"

    var symbol: String {
        switch self {
        case .text: return "text.alignleft"
        case .rich: return "textformat"
        case .link: return "link"
        case .image: return "photo"
        case .file: return "doc"
        case .pdf: return "doc.richtext"
        case .color: return "paintpalette"
        case .other: return "square.on.square"
        }
    }
}

struct Project: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var color: Int
    var members: [UUID] = []

    enum CodingKeys: CodingKey { case id, name, color, members }
}

struct Source: Codable, Equatable {
    var name: String
    var bundleID: String
    static let local = Source(name: "CopyPaste", bundleID: "local.till.CopyPaste")
}

// Preserve the order of items and the order of formats offered by each app.
struct Format: Codable, Equatable {
    let type: String
    let data: Data
}

struct Payload: Codable, Equatable {
    var items: [[Format]]

    var size: Int { items.flatMap { $0 }.reduce(0) { $0 + $1.data.count } }

    var fingerprint: Data {
        var digest = SHA256()
        func length(_ n: Int) {
            withUnsafeBytes(of: UInt64(n).bigEndian) { digest.update(bufferPointer: $0) }
        }
        for item in items {
            length(item.count)
            for format in item.sorted(by: { $0.type < $1.type }) {
                let type = Data(format.type.utf8)
                length(type.count)
                digest.update(data: type)
                length(format.data.count)
                digest.update(data: format.data)
            }
        }
        return Data(digest.finalize())
    }
}

struct Clip: Identifiable, Codable, Equatable {
    var id = UUID()
    var date = Date()
    var lastPasted: Date?
    var source: Source
    var kind: Kind
    var text: String
    var detail: String
    var fingerprint: Data
    var title = ""
    var inHistory = true
    var recognizedText = ""

    var label: String { title.isEmpty ? kind.rawValue : title }
}

struct Filter: Equatable {
    var query = ""
    var kind: Kind?
    var source: String?
    var days: Int?
    var pinnedOnly = false

    var search: SearchQuery { SearchQuery(query) }
}

struct Library: Equatable {
    var clips: [UUID: Clip] = [:]
    var projects: [Project] = []

    func results(project: UUID?, filter: Filter, now: Date = Date()) -> [Clip] {
        var matcher = ClipMatcher(filter: filter, now: now)
        if let project {
            return projects.first { $0.id == project }?.members.compactMap { clips[$0] }
                .filter { matcher.matches($0) } ?? []
        }
        let searching = !matcher.search.terms.isEmpty || filter.kind != nil || filter.source != nil || filter.days != nil
        let pinned = filter.pinnedOnly ? Set(projects.flatMap(\.members)) : nil
        // Sorting only IDs and dates avoids moving every clip's metadata on each keystroke.
        var matches: [(id: UUID, date: Date)] = []
        for clip in clips.values {
            guard pinned?.contains(clip.id) ?? (clip.inHistory || searching), matcher.matches(clip) else { continue }
            matches.append((clip.id, clip.lastPasted ?? clip.date))
        }
        matches.sort { $0.date > $1.date }
        return matches.compactMap { clips[$0.id] }
    }

    @discardableResult
    mutating func record(_ clip: Clip) -> UUID {
        var next = clip
        if let existing = clips.values.first(where: { $0.fingerprint == clip.fingerprint }) {
            next.id = existing.id
            next.title = existing.title
            next.recognizedText = existing.recognizedText
        }
        clips[next.id] = next
        return next.id
    }

    mutating func markPasted(_ ids: [UUID], at date: Date) {
        var seen = Set<UUID>()
        var timestamp = date.timeIntervalSinceReferenceDate
        for id in ids where seen.insert(id).inserted {
            clips[id]?.inHistory = true
            clips[id]?.lastPasted = Date(timeIntervalSinceReferenceDate: timestamp)
            // Keep output order when several items share a paste, including after reload.
            timestamp = timestamp.nextDown
        }
    }

    mutating func pin(_ ids: [UUID], to project: UUID, before target: UUID? = nil) {
        guard let index = projects.firstIndex(where: { $0.id == project }) else { return }
        let moving = Set(ids)
        if let target, moving.contains(target) { return }
        var members = projects[index].members.filter { !moving.contains($0) }
        let position = target.flatMap { members.firstIndex(of: $0) } ?? members.endIndex
        var seen = Set<UUID>()
        members.insert(contentsOf: ids.filter { clips[$0] != nil && seen.insert($0).inserted }, at: position)
        projects[index].members = members
    }

    // Saving a selection should not move the items that are already in the project.
    mutating func addToProject(_ ids: [UUID], to project: UUID) {
        guard let index = projects.firstIndex(where: { $0.id == project }) else { return }
        var saved = Set(projects[index].members)
        let new = ids.filter { clips[$0] != nil && saved.insert($0).inserted }
        projects[index].members.append(contentsOf: new)
    }

    mutating func unpin(_ ids: Set<UUID>, from project: UUID) {
        guard let index = projects.firstIndex(where: { $0.id == project }) else { return }
        projects[index].members.removeAll { ids.contains($0) }
        discardOrphans()
    }

    mutating func removeProject(_ id: UUID) {
        projects.removeAll { $0.id == id }
        discardOrphans()
    }

    mutating func delete(_ ids: Set<UUID>) {
        for id in ids { clips[id] = nil }
        for i in projects.indices { projects[i].members.removeAll { ids.contains($0) } }
    }

    mutating func expire(before cutoff: Date, limit: Int = .max) {
        if limit < clips.count {
            let history = results(project: nil, filter: Filter())
            for clip in history.dropFirst(max(0, limit)) { clips[clip.id]?.inHistory = false }
        }
        for clip in clips.values where clip.inHistory && clip.date < cutoff {
            clips[clip.id]?.inHistory = false
        }
        discardOrphans()
    }

    private mutating func discardOrphans() {
        let pinned = Set(projects.flatMap(\.members))
        for (id, clip) in clips where !clip.inHistory && !pinned.contains(id) {
            clips[id] = nil
        }
    }
}

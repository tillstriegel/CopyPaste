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

    func matches(_ clip: Clip, now: Date, search: SearchQuery) -> Bool {
        if let kind, clip.kind != kind { return false }
        if let source, clip.source.name != source { return false }
        if let days, now.timeIntervalSince(clip.date) > Double(days) * 86400 { return false }
        return search.matches(clip)
    }
}

struct Library: Equatable {
    var clips: [UUID: Clip] = [:]
    var projects: [Project] = []

    func results(project: UUID?, filter: Filter, now: Date = Date()) -> [Clip] {
        let search = filter.search
        if let project {
            return projects.first { $0.id == project }?.members.compactMap { clips[$0] }
                .filter { filter.matches($0, now: now, search: search) } ?? []
        }
        let searching = !search.terms.isEmpty || filter.kind != nil || filter.source != nil || filter.days != nil
        let pinned = filter.pinnedOnly ? Set(projects.flatMap(\.members)) : nil
        return clips.values.filter {
            (pinned?.contains($0.id) ?? ($0.inHistory || searching)) && filter.matches($0, now: now, search: search)
        }.sorted { ($0.lastPasted ?? $0.date) > ($1.lastPasted ?? $1.date) }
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
        let history = results(project: nil, filter: Filter())
        for (offset, clip) in history.enumerated() where clip.date < cutoff || offset >= limit {
            clips[clip.id]?.inHistory = false
        }
        discardOrphans()
    }

    private mutating func discardOrphans() {
        let pinned = Set(projects.flatMap(\.members))
        clips = clips.filter { $0.value.inHistory || pinned.contains($0.key) }
    }
}

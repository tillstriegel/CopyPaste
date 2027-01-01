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
    var openingApps: [Source]?

    enum CodingKeys: CodingKey { case id, name, color, members, openingApps }
}

struct Source: Codable, Hashable {
    var name: String
    var bundleID: String
    static let local = Source(name: "CopyPaste", bundleID: "local.till.CopyPaste")

    static func isListed(_ bundleID: String, in identifiers: some Sequence<String>) -> Bool {
        let value = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        return identifiers.contains { $0.caseInsensitiveCompare(value) == .orderedSame }
    }

    static func options(_ apps: some Sequence<Source>) -> [(source: Source, title: String)] {
        let sorted = apps.sorted { ($0.name, $0.bundleID) < ($1.name, $1.bundleID) }
        let names = Dictionary(grouping: sorted, by: \.name)
        return sorted.map { app in
            let duplicate = (names[app.name]?.count ?? 0) > 1
            let identifier = app.bundleID.isEmpty ? "Unknown app" : app.bundleID
            return (app, duplicate ? "\(app.name) (\(identifier))" : app.name)
        }
    }
}

// Preserve the order of items and the order of formats offered by each app.
struct Format: Codable, Equatable {
    let type: String
    let data: Data

    static func == (lhs: Format, rhs: Format) -> Bool {
        // The fingerprint includes the exact bytes of each format name.
        lhs.type.utf8.elementsEqual(rhs.type.utf8) && lhs.data == rhs.data
    }
}

struct Payload: Codable, Equatable {
    var items: [[Format]]

    var size: Int { items.joined().reduce(0) { $0 + $1.data.count } }

    var hasFormats: Bool {
        guard !items.isEmpty else { return false }
        for item in items {
            guard !item.isEmpty else { return false }
            // AppKit would silently use the last of two values for the same type.
            var types = Set<String>()
            for format in item {
                guard !format.type.isEmpty, !format.type.contains("\0"),
                      types.insert(format.type).inserted else { return false }
            }
        }
        return true
    }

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
    fileprivate var order: (id: UUID, date: Date) { (id, lastPasted ?? date) }
}

enum CopyPeriod: Equatable {
    case recent(Int)
    case dates(Range<Date>)

    // Both selected days are inclusive. The next local midnight can be
    // more or less than 24 hours away when the clocks change.
    static func including(_ first: Date, through last: Date, calendar: Calendar = .current) -> Self? {
        let start = calendar.startOfDay(for: first)
        guard let end = calendar.dateInterval(of: .day, for: last)?.end, start < end else { return nil }
        return .dates(start..<end)
    }

    var title: String {
        switch self {
        case .recent(let days): return days == 1 ? "Last 24 hours" : "Last \(days) days"
        case .dates(let range):
            let formatter = DateIntervalFormatter()
            formatter.dateStyle = .medium
            formatter.timeStyle = .none
            return formatter.string(from: range.lowerBound, to: range.upperBound.addingTimeInterval(-1))
        }
    }
}

struct Filter: Equatable {
    var query = ""
    var kind: Kind?
    var source: Source?
    var period: CopyPeriod?
    var pinnedOnly = false
    var templatesOnly = false

    var search: SearchQuery { SearchQuery(query, allowFilters: true) }
    var hasFilters: Bool { pinnedOnly || templatesOnly || kind != nil || source != nil || period != nil }

    func rollingCutoff(at now: Date) -> Date? {
        guard case .recent(let days) = period else { return nil }
        return now.addingTimeInterval(-Double(days) * 86400)
    }

    func copyPeriods(at now: Date = Date(), calendar: Calendar = .current) -> [(CopyPeriod, String)] {
        var choices: [(CopyPeriod, String)] = []
        // Yesterday may have skipped the current clock time.
        let yesterday = calendar.startOfDay(for: now).addingTimeInterval(-1)
        for (date, title) in [(now, "Today"), (yesterday, "Yesterday")] {
            if let day = CopyPeriod.including(date, through: date, calendar: calendar) {
                choices.append((day, title))
            }
        }
        for days in [1, 7, 30] {
            let recent = CopyPeriod.recent(days)
            choices.append((recent, recent.title))
        }
        if let period, !choices.contains(where: { $0.0 == period }) { choices.append((period, period.title)) }
        return choices
    }
}

struct Library: Equatable {
    var clips: [UUID: Clip] = [:]
    var projects: [Project] = []

    func sourceOptions(including selection: Source?, historyOnly: Bool = false) -> [(source: Source, title: String)] {
        var apps = Set(clips.values.lazy.filter { !historyOnly || $0.inHistory }.map(\.source))
        if let selection { apps.insert(selection) }
        return Source.options(apps)
    }

    func changedClipIDs(since previous: Library) -> Set<UUID> {
        // Project edits usually share the same clip dictionary.
        guard clips != previous.clips else { return [] }
        var changed = Set(previous.clips.keys).subtracting(clips.keys)
        for (id, clip) in clips where previous.clips[id] != clip {
            changed.insert(id)
        }
        return changed
    }

    // Equal timestamps must give the same order after a database reload.
    private func comesFirst(_ lhs: (id: UUID, date: Date), _ rhs: (id: UUID, date: Date)) -> Bool {
        if lhs.date == rhs.date { return lhs.id.uuidString < rhs.id.uuidString }
        return lhs.date > rhs.date
    }

    func inPasteOrder() -> [Clip] {
        // Sort small keys instead of moving the full clip metadata at each comparison.
        clips.values.map(\.order).sorted(by: comesFirst).compactMap { clips[$0.id] }
    }

    func updatingOrder(_ ordered: [Clip], changed: Set<UUID>) -> [Clip] {
        guard !changed.isEmpty else { return ordered }
        if changed.count >= clips.count { return inPasteOrder() }
        var updates = changed.compactMap { clips[$0] }.sorted { comesFirst($0.order, $1.order) }[...]
        var merged: [Clip] = []
        merged.reserveCapacity(clips.count)
        for clip in ordered where !changed.contains(clip.id) {
            while let first = updates.first, comesFirst(first.order, clip.order) {
                merged.append(updates.removeFirst())
            }
            merged.append(clip)
        }
        merged.append(contentsOf: updates)
        return merged
    }

    func results(project: UUID?, filter: Filter, now: Date = Date(), ordered: [Clip]? = nil,
                 limit: Int = .max, isCancelled: @Sendable () -> Bool = { false }) -> [Clip] {
        let matcher = ClipMatcher(filter: filter, now: now)
        let search = matcher.search
        let searching = !search.isEmpty || filter.hasFilters
        let all: [Clip]
        if let project {
            guard let members = projects.first(where: { $0.id == project })?.members else { return [] }
            all = members.compactMap { clips[$0] }
        } else {
            all = ordered ?? inPasteOrder()
            if !searching && limit == .max && all.allSatisfy(\.inHistory) { return all }
        }
        let pins: Set<UUID>?
        if !search.projects.isEmpty {
            let matching = projects.filter { project in
                search.projects.contains(where: project.name.localizedStandardContains)
            }
            pins = Set(matching.flatMap(\.members))
        } else if project == nil && (filter.pinnedOnly || search.pinnedOnly) {
            pins = Set(projects.flatMap(\.members))
        } else {
            pins = nil
        }
        return matcher.results(in: all, limit: limit, isCancelled: isCancelled) { clip in
            pins?.contains(clip.id) ?? (project != nil || clip.inHistory || searching)
        }
    }

    // An imported project can contain a newer copy that has never been in History.
    // Prefer the first visible match and fall back to a project-only item.
    func matchingClip(_ fingerprint: Data, ordered: [Clip]) -> Clip? {
        var saved: Clip?
        for clip in ordered where clip.fingerprint == fingerprint {
            if clip.inHistory { return clip }
            if saved == nil { saved = clip }
        }
        return saved
    }

    @discardableResult
    mutating func record(_ clip: Clip, ordered: [Clip]? = nil) -> UUID {
        var next = clip
        if let existing = matchingClip(clip.fingerprint, ordered: ordered ?? inPasteOrder()) {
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
    mutating func addToProject(_ ids: [UUID], to project: UUID) throws {
        guard let index = projects.firstIndex(where: { $0.id == project }),
              ids.allSatisfy({ clips[$0] != nil }) else {
            throw AppError("The selection or project changed. Select the items again.")
        }
        var saved = Set(projects[index].members)
        let new = ids.filter { saved.insert($0).inserted }
        projects[index].members.append(contentsOf: new)
    }

    func moveIssue(_ selection: Set<UUID>, from source: UUID?) -> AppError? {
        if let source {
            guard let project = projects.first(where: { $0.id == source }),
                  selection.isSubset(of: project.members) else {
                return AppError("The selection changed. Select the items again.")
            }
        } else if !selection.allSatisfy({ clips[$0]?.inHistory == true }) {
            return AppError("To move a project-only item, open its project first.")
        }
        return nil
    }

    // A project may hold the last reference to an item. Check both ends
    // first and pin the whole selection before removing any references.
    mutating func moveToProject(_ ids: [UUID], from source: UUID?, to destination: UUID) throws {
        guard source != destination else { throw AppError("Choose a different project.") }
        let selection = Set(ids)
        if let issue = moveIssue(selection, from: source) { throw issue }
        try addToProject(ids, to: destination)
        if let source {
            unpin(selection, from: source)
        } else {
            // The destination now keeps every selected item.
            for id in selection { clips[id]?.inHistory = false }
        }
    }

    mutating func unpin(_ ids: Set<UUID>, from project: UUID) {
        guard let index = projects.firstIndex(where: { $0.id == project }) else { return }
        projects[index].members.removeAll { ids.contains($0) }
        discardOrphans(in: ids)
    }

    mutating func removeProject(_ id: UUID) {
        guard let index = projects.firstIndex(where: { $0.id == id }) else { return }
        let removed = projects.remove(at: index)
        discardOrphans(in: Set(removed.members))
    }

    mutating func delete(_ ids: Set<UUID>) {
        for id in ids { clips[id] = nil }
        for i in projects.indices { projects[i].members.removeAll { ids.contains($0) } }
    }

    func expiring(before cutoff: Date, limit: Int = .max, ordered: [Clip]? = nil) -> Set<UUID> {
        var expired = Set<UUID>()
        if limit < clips.count {
            var remaining = limit
            // An old copy can be near the front because it was pasted recently.
            for clip in ordered ?? inPasteOrder() where clip.inHistory {
                if clip.date < cutoff || remaining <= 0 { expired.insert(clip.id) }
                else { remaining -= 1 }
            }
        } else if cutoff > .distantPast {
            for clip in clips.values where clip.inHistory && clip.date < cutoff {
                expired.insert(clip.id)
            }
        }
        return expired
    }

    @discardableResult
    mutating func expire(before cutoff: Date, limit: Int = .max, ordered: [Clip]? = nil) -> Set<UUID> {
        let expired = expiring(before: cutoff, limit: limit, ordered: ordered)
        removeFromHistory(expired)
        return expired
    }

    mutating func removeFromHistory(_ ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        let pinned = Set(projects.flatMap(\.members))
        for id in ids {
            if pinned.contains(id) { clips[id]?.inHistory = false }
            else { clips[id] = nil }
        }
    }

    private mutating func discardOrphans(in ids: Set<UUID>) {
        var orphans = ids.filter { clips[$0]?.inHistory == false }
        for project in projects {
            guard !orphans.isEmpty else { return }
            orphans.subtract(project.members)
        }
        for id in orphans { clips[id] = nil }
    }
}

import Foundation

struct HistoryLimits: Equatable {
    var days = 30
    var count: Int?

    func cutoff(at now: Date) -> Date {
        days > 0 ? now.addingTimeInterval(-Double(days) * 86400) : .distantPast
    }
}

struct CleanupFilter: Equatable {
    enum Period: String, CaseIterable {
        case hour = "Last hour", day = "Last 24 hours", week = "Last 7 days", all = "All time"

        func start(at now: Date) -> Date {
            switch self {
            case .hour: now.addingTimeInterval(-3600)
            case .day: now.addingTimeInterval(-86400)
            case .week: now.addingTimeInterval(-7 * 86400)
            case .all: .distantPast
            }
        }
    }

    var period: Period = .all
    var source: Source?
    var kind: Kind?

    func matching(_ library: Library, through now: Date) -> Set<UUID> {
        let start = period.start(at: now)
        var ids = Set<UUID>()
        for clip in library.clips.values where clip.inHistory {
            if period != .all && !(start...now).contains(clip.date) { continue }
            if let source, source != clip.source { continue }
            if let kind, kind != clip.kind { continue }
            ids.insert(clip.id)
        }
        return ids
    }
}

struct CleanupReview: Equatable {
    let ids: Set<UUID>
    let pinned: Set<UUID>
    var deleteCount: Int { ids.count - pinned.count }

    init(_ ids: Set<UUID>, in library: Library) {
        self.ids = ids
        pinned = ids.intersection(library.projects.flatMap(\.members))
    }
}

enum HistoryCleanup {
    case clear(CleanupFilter)
    case limits(HistoryLimits)

    var clearsAll: Bool {
        if case .clear(let filter) = self { return filter == CleanupFilter() }
        return false
    }

    func review(in library: Library, ordered: [Clip], at now: Date) -> CleanupReview {
        let ids: Set<UUID>
        switch self {
        case .clear(let filter): ids = filter.matching(library, through: now)
        case .limits(let limits):
            ids = library.expiring(before: limits.cutoff(at: now), limit: limits.count ?? .max, ordered: ordered)
        }
        return CleanupReview(ids, in: library)
    }
}

import Foundation

struct HistoryLimits: Equatable {
    var days = 30
    var count: Int?

    func cutoff(at now: Date) -> Date {
        days > 0 ? now.addingTimeInterval(-Double(days) * 86400) : .distantPast
    }
}

struct CleanupFilter: Equatable {
    enum Size: Int64, CaseIterable {
        case oneMB = 1_000_000, fiveMB = 5_000_000, tenMB = 10_000_000, twentyFiveMB = 25_000_000
    }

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
    var minimumSize: Size?

    func matching(_ library: Library, through now: Date, sizes: [UUID: Int64]? = nil) -> Set<UUID> {
        let start = period.start(at: now)
        var ids = Set<UUID>()
        for clip in library.clips.values where clip.inHistory {
            if let minimumSize, (sizes?[clip.id] ?? 0) < minimumSize.rawValue { continue }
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
    let deletedBytes: Int64?
    var deleteCount: Int { ids.count - pinned.count }

    init(_ ids: Set<UUID>, in library: Library, sizes: [UUID: Int64]? = nil) {
        self.ids = ids
        let kept = ids.intersection(library.projects.flatMap(\.members))
        pinned = kept
        deletedBytes = sizes.map { sizes in ids.subtracting(kept).reduce(0) { $0 + (sizes[$1] ?? 0) } }
    }
}

enum HistoryCleanup {
    case clear(CleanupFilter)
    case limits(HistoryLimits)

    var clearsAll: Bool {
        if case .clear(let filter) = self { return filter == CleanupFilter() }
        return false
    }

    @MainActor
    func discardsDraft(_ draft: HeldDraft?, review: CleanupReview) -> Bool {
        guard let draft else { return false }
        return clearsAll || !review.ids.isDisjoint(with: draft.draft.ids)
    }

    func review(in library: Library, ordered: [Clip], at now: Date, sizes: [UUID: Int64]? = nil) -> CleanupReview {
        let ids: Set<UUID>
        switch self {
        case .clear(let filter): ids = filter.matching(library, through: now, sizes: sizes)
        case .limits(let limits):
            ids = library.expiring(before: limits.cutoff(at: now), limit: limits.count ?? .max, ordered: ordered)
        }
        return CleanupReview(ids, in: library, sizes: sizes)
    }
}

import Foundation

struct HistoryLimits: Equatable {
    var days = 30
    var count: Int?
    var unpinnedBytes: Int64?

    func cutoff(at now: Date) -> Date {
        days > 0 ? now.addingTimeInterval(-Double(days) * 86400) : .distantPast
    }
}

extension AppError {
    static let wouldRemoveSource = AppError("Saving would delete a source item. Pin it to a project or raise your history limits.")
}

struct StorageTarget {
    let bytes: Int64
    let ordered: [Clip]
    var preserving: Set<UUID> = []

    // Keep a continuous run of the most recently used unpinned items.
    // The newest one stays even if it exceeds the target on its own.
    func excess(in library: Library, sizes: [UUID: Int64], excluding expired: Set<UUID> = []) throws -> Set<UUID> {
        let pinned = Set(library.projects.flatMap(\.members))
        var total: Int64 = 0
        var removed = Set<UUID>()
        for clip in ordered {
            guard clip.inHistory, !expired.contains(clip.id), !pinned.contains(clip.id) else { continue }
            guard let size = sizes[clip.id], size > 0 else { throw AppError.damagedLibrary }
            let first = total == 0
            total += size
            if !first && total > bytes { removed.insert(clip.id) }
        }
        guard removed.isDisjoint(with: preserving) else { throw AppError.wouldRemoveSource }
        return removed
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

extension History {
    enum Removal { case history, everywhere }

    // History searches include clips saved only in projects. Ask before
    // deleting pins, even when the selection also contains ordinary copies.
    func remove(_ ids: Set<UUID>, decide: (CleanupReview, Bool) -> Removal?) {
        guard !ids.isEmpty, !sessionInactive else { return }
        if let project {
            change { $0.unpin(ids, from: project) }
            return
        }
        let review = CleanupReview(ids, in: library)
        if review.pinned.isEmpty {
            change { $0.delete(ids) }
            return
        }
        let before = library
        let inHistory = ids.contains { before.clips[$0]?.inHistory == true }
        guard let choice = decide(review, inHistory), !sessionInactive else { return }
        // The confirmation runs the clipboard timer. Keep unrelated new
        // copies, but ask for a fresh selection if any reviewed item changed.
        guard project == nil, before.projects == library.projects,
              ids.allSatisfy({ before.clips[$0] == library.clips[$0] }) else {
            notice = "The selection changed. Select the items again."
            return
        }
        switch choice {
        case .history:
            guard inHistory, change({ $0.removeFromHistory(ids) }) else { return }
            if filter != Filter() && pendingSave == nil {
                showConfirmation("Items kept in projects still appear in search.")
            }
        case .everywhere:
            change { $0.delete(ids) }
        }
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

    func review(in library: Library, ordered: [Clip], store: Store, at now: Date,
                originalSelection: Set<UUID>? = nil) throws -> CleanupReview {
        var ids: Set<UUID>
        var sizes: [UUID: Int64]?
        switch self {
        case .clear(let filter):
            sizes = try filter.minimumSize.map { try store.itemSizes(atLeast: $0) }
            ids = originalSelection ?? filter.matching(library, through: now, sizes: sizes)
        case .limits(let limits):
            ids = library.expiring(before: limits.cutoff(at: now), limit: limits.count ?? .max, ordered: ordered)
            if let bytes = limits.unpinnedBytes {
                let stored = try store.itemSizes()
                let target = StorageTarget(bytes: bytes, ordered: ordered)
                ids.formUnion(try target.excess(in: library, sizes: stored, excluding: ids))
                sizes = stored
            }
        }
        return CleanupReview(ids, in: library, sizes: sizes)
    }
}

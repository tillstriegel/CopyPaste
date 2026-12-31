import Foundation

// Keep only the changed rows. A later clipboard capture can coexist with an older edit.
struct EditHistory {
    enum Action {
        case edit, undo, redo, restoreWithExpiry, capture(Clip), automatic, discard

        func warning(removed: Int, limit: UndoLimit?, discardsDraft: Bool) -> Warning? {
            if let limit, removed > 0 { return .permanentDeletion(removed, limit, discardsDraft: discardsDraft) }
            switch self {
            case .edit, .undo, .redo, .restoreWithExpiry: return discardsDraft ? .discardDraft : nil
            // Cleanup has its own review. Expiry and capture must never wait for a dialog.
            case .capture, .automatic, .discard: return nil
            }
        }
    }

    enum Warning: Equatable {
        case discardDraft
        case permanentDeletion(Int, UndoLimit, discardsDraft: Bool)
    }

    enum UndoLimit: String {
        case size = "This selection exceeds the 64 MiB limit for Undo."
        case unreadable = "CopyPaste cannot read one or more items to save a copy for Undo."
    }

    struct Step {
        let ids: Set<UUID>
        var clips: [UUID: Clip] = [:]
        let projects: [Project]?
        var payloads: [UUID: Payload] = [:]
        var removed: Set<UUID> = []
        var bytes = 0

        func restore(in library: inout Library) {
            for id in ids { library.clips[id] = clips[id] }
            if let projects { library.projects = projects }
        }

        func conflicts(with capture: Clip) -> Bool {
            // A deleted item can come back with a new ID. Do not restore it twice.
            ids.contains(capture.id) || payloads.keys.contains { clips[$0]?.fingerprint == capture.fingerprint }
        }
    }

    private var past: [Step] = []
    private var future: [Step] = []
    private static let byteLimit = 64 * 1024 * 1024
    var undo: Step? { past.last }
    var redo: Step? { future.last }

    private mutating func discardThroughLastConflict(_ conflicts: (Step) -> Bool) {
        if let i = past.lastIndex(where: conflicts) { past.removeFirst(i + 1) }
        if let i = future.lastIndex(where: conflicts) { future.removeFirst(i + 1) }
    }

    mutating func forgetExpired(_ ids: Set<UUID>, in library: Library) {
        guard !ids.isEmpty else { return }
        let kept = ids.filter { library.clips[$0] != nil }
        discardThroughLastConflict { step in
            if !step.ids.isDisjoint(with: ids) { return true }
            guard let projects = step.projects else { return false }
            // A project snapshot must neither refer to a removed item nor
            // drop the last pin that keeps an expired item in the library.
            return ids.intersection(projects.lazy.flatMap(\.members)) != kept
        }
    }

    mutating func record(_ action: Action, from library: Library, to next: Library,
                         changed: Set<UUID>, replacing: Set<UUID>, store: Store) throws -> UndoLimit? {
        switch action {
        case .discard, .restoreWithExpiry:
            self = EditHistory()
            return nil
        case .automatic: return nil
        case .capture(let clip):
            discardThroughLastConflict { $0.conflicts(with: clip) }
            return nil
        case .edit: future.removeAll()
        case .undo: past.removeLast()
        case .redo: future.removeLast()
        }

        let projects = library.projects == next.projects ? nil : library.projects
        var step = Step(ids: changed, projects: projects)
        for id in changed {
            guard let clip = library.clips[id] else { continue }
            step.clips[id] = clip
            // Removing a pin from the timeline changes only its metadata.
            // Undo should reselect it along with any deleted items.
            if next.clips[id] == nil || (projects == nil && clip.inHistory && next.clips[id]?.inHistory == false) {
                step.removed.insert(id)
            }
            if replacing.contains(id) {
                let payload: Payload
                do { payload = try store.payload(for: clip) }
                catch let error as AppError where error == .damagedItem && next.clips[id] == nil {
                    self = EditHistory()
                    return .unreadable
                }
                step.bytes += payload.size
                if step.bytes > Self.byteLimit {
                    self = EditHistory()
                    return .size
                }
                step.payloads[id] = payload
            }
        }
        if case .undo = action { future.append(step) }
        else { past.append(step) }

        var bytes = (past + future).reduce(0) { $0 + $1.bytes }
        while bytes > Self.byteLimit || past.count + future.count > 20 {
            if past.count >= future.count { bytes -= past.removeFirst().bytes }
            else { bytes -= future.removeFirst().bytes }
        }
        return nil
    }

    // Pasting and automatic text recognition are not edits. Keep their results across undo.
    mutating func updateMetadata(_ ids: Set<UUID>, in library: Library, update: (inout Clip, Clip) -> Void) {
        func apply(to steps: inout [Step]) {
            for i in steps.indices {
                for id in ids {
                    guard var saved = steps[i].clips[id], let current = library.clips[id] else { continue }
                    update(&saved, current)
                    steps[i].clips[id] = saved
                }
            }
        }
        apply(to: &past)
        apply(to: &future)
    }
}

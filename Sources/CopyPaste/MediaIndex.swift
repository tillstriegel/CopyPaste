import Combine
import Foundation

// Automatic recognition and an explicit scan share one worker. Read one payload
// at a time, and put newly copied items ahead of the backlog.
@MainActor
final class MediaIndex: ObservableObject {
    @Published private(set) var remaining = 0
    @Published private(set) var summary: String?
    private var queue: [UUID] = []
    private var waiting: Set<UUID> = []
    private var reviewed: Set<UUID> = []
    private var worker: Task<Void, Never>?
    private var current: UUID?

    func enqueue(_ ids: [UUID], in history: History, report: Bool = false) {
        if report { reviewed = Set(ids) }
        for id in ids.reversed() where waiting.insert(id).inserted { queue.append(id) }
        remaining = waiting.count + (current == nil ? 0 : 1)
        start(in: history)
    }

    private func start(in history: History) {
        guard worker == nil, !queue.isEmpty else { return }
        summary = nil
        worker = Task { [weak history] in
            // Stopping a Vision request can take time. A new copy waits for its return.
            defer {
                worker = nil
                if let history { start(in: history) }
            }
            var checked = 0
            var indexed = 0
            while !Task.isCancelled, let id = queue.popLast() {
                guard let history, waiting.remove(id) != nil else { continue }
                current = id
                await history.recognize(id, extract: false)
                guard !Task.isCancelled else { return }
                if reviewed.remove(id) != nil {
                    checked += 1
                    if history.library.clips[id]?.recognizedText.isEmpty == false { indexed += 1 }
                }
                current = nil
                remaining = waiting.count
            }
            if !Task.isCancelled && checked > 0 {
                if checked == 1 { summary = indexed == 1 ? "Indexed one item." : "No text was indexed." }
                else { summary = "Indexed \(indexed.formatted()) of \(checked.formatted()) items." }
            }
        }
    }

    func forget(_ ids: Set<UUID>) {
        guard !waiting.isDisjoint(with: ids) else { return }
        waiting.subtract(ids)
        reviewed.subtract(ids)
        remaining = waiting.count + (current == nil ? 0 : 1)
    }

    func stop() {
        worker?.cancel()
        current = nil
        queue.removeAll()
        waiting.removeAll()
        reviewed.removeAll()
        remaining = 0
        summary = nil
    }
}

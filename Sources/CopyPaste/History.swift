import AppKit
import Combine

@MainActor
final class History: ObservableObject {
    let store: Store
    let board: NSPasteboard
    let defaults: UserDefaults
    private var lastChange: Int
    private var reading = false
    private var previous: (library: Library, payloads: [UUID: Payload])?
    private let thumbnails = NSCache<NSUUID, NSImage>()

    @Published private(set) var library: Library
    @Published private(set) var results: [Clip] = []
    @Published private(set) var project: UUID?
    @Published private(set) var selection: Set<UUID> = []
    @Published private(set) var cursor: UUID?
    private var anchor: UUID?
    @Published var filter = Filter() {
        didSet { if oldValue != filter { refresh(reset: true) } }
    }
    @Published var notice: String?
    @Published var shortcutWarning: String?
    @Published var paused: Bool {
        didSet {
            lastChange = board.changeCount
            defaults.set(paused, forKey: "paused")
        }
    }
    @Published var retention: Int {
        didSet { defaults.set(retention, forKey: "days") }
    }
    @Published var excluded: [String] {
        didSet { defaults.set(excluded, forKey: "excluded") }
    }
    @Published var compact: Bool {
        didSet { defaults.set(compact, forKey: "compact") }
    }
    @Published var plainByDefault: Bool {
        didSet { defaults.set(plainByDefault, forKey: "plain") }
    }
    @Published var stack: [UUID] = []
    @Published var collecting = false
    var canUndo: Bool { previous != nil }
    var selected: [UUID] { results.compactMap { selection.contains($0.id) ? $0.id : nil } }

    init(store: Store, board: NSPasteboard, defaults: UserDefaults) throws {
        self.store = store
        self.board = board
        self.defaults = defaults
        lastChange = board.changeCount
        library = try store.load()
        paused = defaults.bool(forKey: "paused")
        retention = defaults.object(forKey: "days") as? Int ?? 30
        excluded = defaults.stringArray(forKey: "excluded") ?? []
        compact = defaults.bool(forKey: "compact")
        plainByDefault = defaults.bool(forKey: "plain")
        thumbnails.countLimit = 60
        refresh(reset: true)
    }

    func poll(source: Source) {
        let count = board.changeCount
        guard count != lastChange, !reading else { return }
        lastChange = count
        guard !paused else { return }
        reading = true
        defer { reading = false }
        do {
            guard let capture = try Capture.read(board, source: source, excluded: Set(excluded)),
                  board.changeCount == count, !paused else { return }
            if let id = add(capture), collecting { stack.append(id) }
        } catch { notice = error.localizedDescription }
    }

    func capture(_ id: UUID) throws -> Capture {
        guard let clip = library.clips[id] else { throw AppError("Item no longer available.") }
        return try Capture(clip: clip, payload: store.payload(id))
    }

    func thumbnail(_ id: UUID) -> NSImage? {
        if let image = thumbnails.object(forKey: id as NSUUID) { return image }
        guard let data = try? store.payload(id).imageData,
              let image = data.thumbnail(maxPixels: 540) else { return nil }
        let result = NSImage(cgImage: image, size: .zero)
        thumbnails.setObject(result, forKey: id as NSUUID)
        return result
    }

    @discardableResult
    func write(_ ids: [UUID], plain: Bool) -> Bool {
        do {
            try Payload.write(ids.map(capture), plain: plain, to: board)
            lastChange = board.changeCount
            return true
        } catch {
            notice = error.localizedDescription
            return false
        }
    }

    @discardableResult
    func add(_ capture: Capture, to destination: UUID? = nil) -> UUID? {
        var next = library
        let id = next.record(capture.clip)
        if let destination { next.pin([id], to: destination) }
        trim(&next)
        guard commit(next, payloads: [id: capture.payload], undoable: false) else { return nil }
        return id
    }

    func replace(_ id: UUID, with capture: Capture) {
        guard let original = library.clips[id] else { return }
        var edit = capture.clip
        edit.id = id
        edit.title = original.title
        edit.date = original.date
        edit.inHistory = original.inHistory
        edit.source = original.source
        var next = library
        next.clips[id] = edit
        commit(next, payloads: [id: capture.payload])
    }

    func change(_ edit: (inout Library) -> Void) {
        var next = library
        edit(&next)
        commit(next)
    }

    func prune(clear: Bool = false) {
        var next = library
        if clear {
            next.expire(before: .distantFuture)
            previous = nil
            thumbnails.removeAllObjects()
        } else { trim(&next) }
        if library != next { commit(next, undoable: false) }
    }

    private func trim(_ next: inout Library) {
        guard retention > 0 else { return }
        next.expire(before: Date().addingTimeInterval(-Double(retention) * 86400))
    }

    func undo() {
        guard let previous else { return }
        commit(previous.library, payloads: previous.payloads, undoable: false)
    }

    @discardableResult
    private func commit(_ next: Library, payloads: [UUID: Payload] = [:], undoable: Bool = true) -> Bool {
        do {
            let removed = Set(library.clips.keys).subtracting(next.clips.keys)
            let affected = removed.union(payloads.keys)
            var backup: [UUID: Payload] = [:]
            var keepUndo = undoable
            if keepUndo {
                var size = 0
                for id in affected where library.clips[id] != nil {
                    let payload = try store.payload(id)
                    size += payload.size
                    if size > 64 * 1024 * 1024 { keepUndo = false; break }
                    backup[id] = payload
                }
            }
            try store.save(from: library, to: next, payloads: payloads)
            previous = keepUndo ? (library, backup) : nil
            for id in affected { thumbnails.removeObject(forKey: id as NSUUID) }
            library = next
            stack.removeAll { removed.contains($0) }
            if let project, !library.projects.contains(where: { $0.id == project }) { self.project = nil }
            refresh()
            return true
        } catch {
            notice = error.localizedDescription
            return false
        }
    }

    func show(_ id: UUID?) {
        project = id
        filter = Filter()
        refresh(reset: true)
    }

    func cycle(_ delta: Int) {
        let all = [nil] + library.projects.map { Optional($0.id) }
        let index = all.firstIndex(of: project) ?? 0
        show(all[(index + delta + all.count) % all.count])
    }

    private func refresh(reset: Bool = false) {
        let oldIndex = results.firstIndex { $0.id == cursor } ?? 0
        results = library.results(project: project, filter: filter)
        let available = Set(results.map(\.id))
        selection.formIntersection(available)
        if reset || selection.isEmpty {
            let index = reset ? 0 : min(oldIndex, results.count - 1)
            cursor = index >= 0 && index < results.count ? results[index].id : nil
            selection = Set([cursor].compactMap { $0 })
            anchor = cursor
        } else if cursor == nil || !selection.contains(cursor!) {
            cursor = selected.first
            anchor = cursor
        }
    }

    func select(_ id: UUID, extend: Bool = false, toggle: Bool = false) {
        guard let end = results.firstIndex(where: { $0.id == id }) else { return }
        if extend, let start = results.firstIndex(where: { $0.id == anchor }) {
            selection = Set(results[min(start, end)...max(start, end)].map(\.id))
        } else if toggle {
            if selection.contains(id) {
                guard selection.count > 1 else { return }
                selection.remove(id)
                cursor = selected.first
                anchor = cursor
                return
            }
            selection.insert(id)
            anchor = id
        } else {
            selection = [id]
            anchor = id
        }
        cursor = id
    }

    func move(_ delta: Int, extend: Bool) {
        guard !results.isEmpty else { return }
        let index = results.firstIndex { $0.id == cursor } ?? 0
        select(results[max(0, min(results.count - 1, index + delta))].id, extend: extend)
    }

    func selectAll() { selection = Set(results.map(\.id)) }
}

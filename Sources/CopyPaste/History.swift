import AppKit
import Combine

enum PauseDuration: Int, CaseIterable {
    case fiveMinutes = 5, fifteenMinutes = 15, oneHour = 60

    var title: String { self == .oneHour ? "1 Hour" : "\(rawValue) Minutes" }
}

@MainActor
final class History: ObservableObject {
    let store: Store
    let board: NSPasteboard
    let defaults: UserDefaults
    private var lastChange: Int
    private var captureBlocked = false
    private var captureRevision = 0
    var sessionInactive = false {
        didSet {
            discardPendingSave()
            if !sessionInactive {
                skipPendingCopy()
                resumeIfDue(at: Date())
            }
        }
    }
    private var pendingSwitch: (change: Int, from: Source, to: Source)?
    let mediaIndex = MediaIndex()
    private var activeRecognitions = 0
    private var indexRevision = 0
    private var edits = EditHistory()
    private let thumbnails = NSCache<NSUUID, NSImage>()
    private let thumbnailRenderer: ClipImageLoader
    let imagePreview: ClipImageLoader
    let reader: ClipReader
    private let searchWorker = LibrarySearch()
    private var searchTask: Task<Void, Never>?
    private var changesDuringSearch = Set<UUID>()

    @Published private(set) var library: Library
    private var ordered: [Clip]
    @Published private(set) var results: [Clip] = []
    @Published private(set) var project: UUID? {
        didSet { if project != oldValue { dismissConfirmation() } }
    }
    @Published private(set) var selection: Set<UUID> = [] {
        didSet {
            if selection != oldValue { dismissConfirmation() }
            // All visible menus share this check. Refresh also updates the selection
            // when the same clips gain or lose recognized text.
            let clips = library.clips
            canUsePasteSpecial = !selection.isEmpty && selection.allSatisfy { clips[$0]?.canUsePasteSpecial == true }
            canFillFields = selection.count == 1 && selection.contains { clips[$0]?.hasFieldMarkers == true }
        }
    }
    private(set) var canUsePasteSpecial = false
    private(set) var canFillFields = false
    @Published private(set) var cursor: UUID?
    private var anchor: UUID?
    @Published var filter = Filter() {
        didSet {
            guard filter != oldValue else { return }
            dismissConfirmation()
            if (filter.templatesOnly || !filter.query.isEmpty) && ClipMatcher.isLarge(ordered) { startSearch() }
            else { refresh(reset: true) }
        }
    }
    var isSearching: Bool { searchTask != nil }
    @Published var presentation = 0
    @Published var draft: PasteDraft?
    @Published var heldDraft: HeldDraft?
    @Published var projectPicker: ProjectPicker?
    @Published var notice: String? {
        didSet {
            confirmationUntil = nil
            // A retry belongs to this warning. Dismissing or replacing it ends the offer.
            if pendingSave != nil { pendingSave = nil }
        }
    }
    @Published private(set) var pendingSave: PendingSave?
    private var confirmationUntil: Date?
    @Published var transferringProject = false
    @Published private(set) var spaceRecovery: Task<Store.Usage, Error>?
    @Published private(set) var clipboardAccessDenied = false
    @Published var unavailableShortcuts: [Shortcut] = []
    @Published var recordingShortcut: Shortcut?
    @Published var shortcutError: String?
    @Published var bindings: KeyBindings {
        didSet { bindings.save(to: defaults) }
    }
    @Published var paused: Bool {
        didSet {
            // Never collect a copy that was already on the clipboard at resume time.
            skipPendingCopy()
            defaults.set(paused, forKey: "paused")
            if !paused { resumeAt = nil }
        }
    }
    @Published private(set) var resumeAt: Date? {
        didSet { defaults.set(resumeAt, forKey: "resumeAt") }
    }
    @Published var limits: HistoryLimits {
        didSet {
            defaults.set(limits.days, forKey: "days")
            defaults.set(limits.count, forKey: "historyLimit")
            defaults.set(limits.unpinnedBytes, forKey: "historyByteLimit")
        }
    }
    @Published var excluded: [String] {
        didSet {
            if oldValue.contains(where: { !Source.isListed($0, in: excluded) }) {
                // Resume at the next copy. The pending clipboard can still
                // belong to an app that was ignored when the copy was made.
                skipPendingCopy()
            } else if oldValue != excluded {
                captureRevision += 1
                discardPendingSave()
            }
            defaults.set(excluded, forKey: "excluded")
        }
    }
    @Published var layout: ShelfLayout {
        didSet {
            defaults.set(layout == .list, forKey: "listView")
            if layout != .list { defaults.set(layout == .compact, forKey: "compact") }
        }
    }
    @Published var plainByDefault: Bool {
        didSet { defaults.set(plainByDefault, forKey: "plain") }
    }
    @Published var appFormats: [AppFormat] {
        didSet { defaults.set(try? PropertyListEncoder().encode(appFormats), forKey: "appFormats") }
    }
    @Published var copyOnlyMode: Bool {
        didSet { defaults.set(copyOnlyMode, forKey: "copyOnlyMode") }
    }
    @Published private(set) var accessibilityAllowed = DirectPaste.enabled
    var directPasteEnabled: Bool { !copyOnlyMode && accessibilityAllowed }
    @Published var indexImages: Bool {
        didSet { defaults.set(indexImages, forKey: "indexImages") }
    }
    @Published var indexPDFs: Bool {
        didSet { defaults.set(indexPDFs, forKey: "indexPDFs") }
    }
    @Published private(set) var rotating: UUID?
    @Published var stack = PasteStack() {
        didSet {
            if let ids = heldDraft?.draft.stackEntries, !ids.isEmpty,
               !ids.isSubset(of: stack.entries.map(\.id)) { heldDraft = nil }
            // Collecting a copy can pause the stack and then append that same copy.
            // Keep the reason visible until the user resumes or closes the stack.
            if let stackError, oldValue.state != .paused || stack.state != .paused {
                if notice == stackError { notice = nil }
                self.stackError = nil
            }
        }
    }
    @Published var stackError: String?
    @Published var stackShortcuts: [Shortcut: KeyChord] = [:]
    var activeLayout: ShelfLayout { draft == nil && projectPicker == nil ? layout : .list }
    var canUndo: Bool { edits.undo != nil }
    var canRedo: Bool { edits.redo != nil }
    var canUndoDelete: Bool { edits.undo?.removed.isEmpty == false }
    var confirmEdit: ((EditHistory.Warning) -> Bool)?
    var selected: [UUID] {
        let selection = selection
        if selection.count <= 1 { return Array(selection) }
        if selection.count == results.count { return results.map(\.id) }
        return results.compactMap { selection.contains($0.id) ? $0.id : nil }
    }

    init(store: Store, board: NSPasteboard, defaults: UserDefaults) throws {
        self.store = store
        reader = ClipReader(store: store)
        thumbnailRenderer = ClipImageLoader(store: store, maxPixels: 540)
        imagePreview = ClipImageLoader(store: store, maxPixels: 4096)
        self.board = board
        self.defaults = defaults
        lastChange = board.changeCount
        let saved = try store.load()
        library = saved
        ordered = saved.inPasteOrder()
        bindings = KeyBindings.load(from: defaults)
        paused = defaults.bool(forKey: "paused")
        resumeAt = defaults.bool(forKey: "paused") ? defaults.object(forKey: "resumeAt") as? Date : nil
        let count = defaults.integer(forKey: "historyLimit")
        let bytes = defaults.integer(forKey: "historyByteLimit")
        limits = HistoryLimits(days: defaults.object(forKey: "days") as? Int ?? 30,
                               count: count > 0 ? count : nil, unpinnedBytes: bytes > 0 ? Int64(bytes) : nil)
        excluded = defaults.stringArray(forKey: "excluded") ?? []
        layout = defaults.bool(forKey: "listView") ? .list : (defaults.bool(forKey: "compact") ? .compact : .cards)
        plainByDefault = defaults.bool(forKey: "plain")
        appFormats = defaults.data(forKey: "appFormats").flatMap {
            try? PropertyListDecoder().decode([AppFormat].self, from: $0)
        } ?? []
        copyOnlyMode = defaults.bool(forKey: "copyOnlyMode")
        indexImages = defaults.object(forKey: "indexImages") as? Bool ?? true
        indexPDFs = defaults.bool(forKey: "indexPDFs")
        thumbnails.countLimit = 60
        refreshClipboardAccess()
        resumeIfDue(at: Date())
        refresh(reset: true)
    }

    // The footer also holds search and selection controls. Give them back when
    // the user moves on. Only successful actions get a deadline.
    func showConfirmation(_ message: String, now: Date = Date()) {
        notice = message
        confirmationUntil = now.addingTimeInterval(4)
    }

    func dismissConfirmation(ifDueBy date: Date = .distantFuture) {
        if let confirmationUntil, confirmationUntil <= date { notice = nil }
    }

    func pause(for duration: PauseDuration?, now: Date = Date()) {
        paused = true
        resumeAt = duration.map { now.addingTimeInterval(Double($0.rawValue * 60)) }
    }

    func resumeIfDue(at now: Date) {
        if let resumeAt, resumeAt <= now { paused = false }
    }

    func refreshPermissions() {
        let allowed = DirectPaste.enabled
        if allowed != accessibilityAllowed { accessibilityAllowed = allowed }
        refreshClipboardAccess()
    }

    private func refreshClipboardAccess() {
        guard #available(macOS 15.4, *) else { return }
        let denied = board.accessBehavior == .alwaysDeny
        if denied != clipboardAccessDenied {
            captureRevision += 1
            discardPendingSave()
            clipboardAccessDenied = denied
        }
    }

    private func protectSkippedCopy() {
        if stack.state == .collecting && !stack.entries.isEmpty { stack.prefersClipboard = true }
    }

    private func skipPendingCopy(afterReclaim: Bool = false) {
        captureRevision += 1
        let count = board.changeCount
        if !afterReclaim || lastChange != count { discardPendingSave() }
        if lastChange != count { protectSkippedCopy() }
        lastChange = count
        pendingSwitch = nil
    }

    // Secure entry can run the clipboard timer. Skip any final copy even if
    // the dialog closes before the next timer tick. Keep timed pauses intact.
    func withoutCapture<T>(_ action: () -> T) -> T {
        let previous = captureBlocked
        captureBlocked = true
        defer {
            skipPendingCopy()
            captureBlocked = previous
        }
        return action()
    }

    // Only the system clipboard follows the active app. Private boards may
    // supply a source explicitly and must not pick up an unrelated app name.
    private var clipboardSource: Source { board.name == .general ? .frontmost : .local }

    // Both clipboard and drag providers can run the event loop. Discard the
    // entire group if a pause, app exclusion or permission change intervenes.
    func readCopy(_ pasteboard: NSPasteboard, source: Source, leaving: Source? = nil) throws -> Capture? {
        guard !captureBlocked, !sessionInactive, !paused, spaceRecovery == nil else { return nil }
        if pasteboard === board {
            refreshClipboardAccess()
            guard !clipboardAccessDenied else { return nil }
        }
        let revision = captureRevision
        captureBlocked = true
        defer { captureBlocked = false }
        let capture = try Capture.read(pasteboard, source: source, excluded: Set(excluded), leaving: leaving)
        if pasteboard === board { refreshClipboardAccess() }
        guard !sessionInactive, spaceRecovery == nil, captureRevision == revision else { return nil }
        return capture
    }

    func poll(source: Source? = nil, leaving: Source? = nil) {
        guard !sessionInactive else { return }
        let count = board.changeCount
        guard count != lastChange, spaceRecovery == nil else { return }
        // A provider can run the event loop while supplying data. Keep the
        // first switch for a newer copy, but read it on the next timer tick.
        if pendingSwitch?.change != count { pendingSwitch = nil }
        if let leaving, pendingSwitch == nil {
            pendingSwitch = (count, leaving, source ?? clipboardSource)
        }
        guard !captureBlocked else { return }
        let appSwitch = pendingSwitch
        pendingSwitch = nil
        discardPendingSave()
        lastChange = count
        do {
            let capture = try readCopy(board, source: appSwitch?.to ?? source ?? clipboardSource, leaving: appSwitch?.from)
            guard !sessionInactive, board.changeCount == count else { return }
            guard let capture else { protectSkippedCopy(); return }
            if saveCopy(capture) { return }
            if canRetrySave { pendingSave = .copy(UnsavedCopy(capture.clip, version: count)) }
        } catch { notice = error.localizedDescription }
        // A failed save can leave the only copy on the clipboard. Release
        // the stack shortcut so a regular paste can still use it.
        if stack.state == .collecting {
            stack.pause()
            stackError = Self.unsavedStackMessage
        }
    }

    private static let unsavedStackMessage = "The last copy wasn’t saved. Press ⌘V to paste it."

    private var canRetrySave: Bool {
        notice == AppError.busyLibrary.message || notice == AppError.diskFull.message
    }

    enum PendingSave {
        case copy(UnsavedCopy)
        case pasteOrder([UUID], Date)

        var warning: String {
            switch self {
            case .copy: return "Copy not saved"
            case .pasteOrder: return "Paste order not saved"
            }
        }
    }

    var unsavedCopy: UnsavedCopy? {
        guard case let .copy(copy) = pendingSave else { return nil }
        return copy
    }

    // Keep no clipboard contents after a failed save. A retry must read the
    // same copy again, with all current privacy checks still in effect.
    struct UnsavedCopy {
        let version: Int
        let source: Source
        let date: Date
        let fingerprint: Data

        init(_ clip: Clip, version: Int) {
            self.version = version
            source = clip.source
            date = clip.date
            fingerprint = clip.fingerprint
        }
    }

    private func discardPendingSave() {
        if pendingSave != nil { notice = nil }
        if stackError == Self.unsavedStackMessage { stackError = nil }
    }

    func retrySave() {
        guard !sessionInactive, !captureBlocked, spaceRecovery == nil else { return }
        if case let .pasteOrder(ids, date) = pendingSave {
            guard board.changeCount == lastChange else {
                discardPendingSave()
                return
            }
            // The clipboard write already succeeded. Never send the paste key again.
            markPasted(ids, at: date)
            if notice == nil { showConfirmation("Saved the paste order.") }
            return
        }
        guard let failed = unsavedCopy else { return }
        do {
            guard board.changeCount == failed.version,
                  let current = try readCopy(board, source: failed.source),
                  board.changeCount == failed.version, unsavedCopy != nil,
                  current.clip.fingerprint == failed.fingerprint else {
                discardPendingSave()
                return
            }
            var clip = current.clip
            clip.date = failed.date
            guard let id = add(Capture(clip: clip, payload: current.payload)) else {
                if canRetrySave { pendingSave = .copy(failed) }
                return
            }
            discardPendingSave()
            reveal(id, in: nil)
            showConfirmation("Saved the last copy to History.")
        } catch { notice = error.localizedDescription }
    }

    func saveCopy(_ capture: Capture) -> Bool {
        let collecting = stack.state == .collecting
        guard let id = add(capture) else { return false }
        if collecting { stack.add([id]) }
        return true
    }

    // A copy made before the click belongs before the selection in an active
    // stack, or only in History if the stack has not started yet.
    func prepareStackAddition(_ ids: [UUID]) -> Bool {
        guard !ids.isEmpty, !sessionInactive, !captureBlocked else { return false }
        let state = stack.state
        let shelf = presentation
        let sources = library.clips
        let version = board.changeCount
        poll()
        guard !sessionInactive, presentation == shelf, stack.state == state, unsavedCopy == nil else { return false }
        guard lastChange == version, board.changeCount == version else {
            notice = Capture.clipboardChanged.message
            return false
        }
        // Saving a pending copy can evict a selected clip at the History limit.
        for id in ids {
            guard let source = sources[id], library.clips[id]?.fingerprint == source.fingerprint else {
                notice = "The selection changed. Choose the items to add again."
                return false
            }
        }
        return true
    }

    func capture(_ id: UUID) throws -> Capture {
        guard let clip = library.clips[id] else { throw AppError("Item no longer available.") }
        return try Capture.restore(clip, from: store.payload(for: clip))
    }

    func capturesForOutput(_ items: [PasteItem], plain: Bool) throws -> [Capture] {
        if items.count == 1, let first = items.first, first.fragment == nil {
            return [try capture(first.clipID)]
        }
        var remaining = Capture.maximumBytes
        var loaded: [UUID: Capture] = [:]
        return try items.map { entry in
            let id = entry.clipID
            // A stack can contain the same item more than once.
            let item: Capture
            if let fragment = entry.fragment {
                guard library.clips[id] != nil else { throw AppError("Item no longer available.") }
                item = .text(fragment)
            } else if let cached = loaded[id] { item = cached }
            else {
                let source = try capture(id)
                item = plain && source.clip.canPasteText ? .text(source.clip.text) : source
                loaded[id] = item
            }
            remaining -= item.payload.size
            guard remaining >= 0 else { throw Capture.oversizedSelection }
            return item
        }
    }

    func cachedThumbnail(for clip: Clip) -> NSImage? {
        guard library.clips[clip.id]?.fingerprint == clip.fingerprint else { return nil }
        return thumbnails.object(forKey: clip.id as NSUUID)
    }

    func thumbnail(for clip: Clip) async -> NSImage? {
        if let cached = cachedThumbnail(for: clip) { return cached }
        guard let image = await thumbnailRenderer.image(for: clip),
              !Task.isCancelled, library.clips[clip.id]?.fingerprint == clip.fingerprint else { return nil }
        let result = NSImage(cgImage: image, size: .zero)
        thumbnails.setObject(result, forKey: clip.id as NSUUID)
        return result
    }

    @discardableResult
    func write(_ ids: [UUID], plain: Bool, copyOnly: Bool = false, asText text: String? = nil) -> Int? {
        guard let version = putOnClipboard(ids.map(PasteItem.clip), plain: plain, asText: text) else { return nil }
        // An explicit copy must leave ⌘V available to the destination.
        if copyOnly {
            if stack.state == .collecting { stack.pause() }
        } else {
            markPasted(ids)
        }
        return version
    }

    func putOnClipboard(_ items: [PasteItem], plain: Bool, asText text: String? = nil) -> Int? {
        writeClipboard {
            guard !items.isEmpty, text?.isEmpty != true, items.allSatisfy({ library.clips[$0.clipID] != nil }) else {
                throw AppError("No text or the selected items are no longer available.")
            }
            if let text { return [try Payload.textItem(text)] }
            if items.allSatisfy({ $0.fragment != nil }) {
                // Split fields are already plain text. Skip format detection for each value.
                let joined = try Capture.joinedText(items.compactMap(\.fragment))
                return [try Payload.textItem(joined)]
            }
            return try Payload.output(capturesForOutput(items, plain: plain), plain: plain)
        }
    }

    func copyFromEditor(_ selection: NSAttributedString, rich: Bool) -> Bool {
        copyWithoutSaving { [try Capture.editedText(selection, rich: rich)] }
    }

    func copyWithoutSaving(_ prepare: () throws -> [Capture]) -> Bool {
        let version = writeClipboard { try Payload.output(prepare(), plain: false) }
        guard version != nil else { return false }
        stack.pause()
        return true
    }

    private func writeClipboard(_ prepare: () throws -> [NSPasteboardItem]) -> Int? {
        guard !sessionInactive else { return nil }
        guard !captureBlocked else {
            notice = "A copy is in progress. Try again in a moment."
            return nil
        }
        captureBlocked = true
        defer { captureBlocked = false }
        do {
            lastChange = try Payload.write(to: board, replacing: lastChange, prepare: prepare)
            discardPendingSave()
            if notice == Capture.clipboardChanged.message { notice = nil }
            if stack.prefersClipboard { stack.prefersClipboard = false }
            return lastChange
        } catch {
            notice = error.localizedDescription
            return nil
        }
    }

    func markPasted(_ ids: [UUID], at date: Date = Date()) {
        var next = library
        next.markPasted(ids, at: date)
        let changed = Set(ids)
        var expired = Set<UUID>()
        // Pasting from a project can return a hidden item to an already full history.
        if limits.count != nil && changed.contains(where: { library.clips[$0]?.inHistory == false }) {
            expired = trim(&next, changed: changed, cutoff: .distantPast)
        }
        guard commit(next, action: .automatic, changedIDs: changed, expired: expired) else {
            if canRetrySave {
                notice = notice == AppError.busyLibrary.message
                    ? "Library busy. Paste order wasn’t saved."
                    : "Paste order wasn’t saved. Free some space."
                pendingSave = .pasteOrder(ids, date)
            }
            return
        }
        edits.updateMetadata(changed, in: next) { saved, pasted in
            saved.lastPasted = pasted.lastPasted
            saved.inHistory = pasted.inHistory
        }
    }

    @discardableResult
    func add(_ capture: Capture, to destination: UUID? = nil, manual: Bool = false,
             preserving sources: Set<UUID> = []) -> UUID? {
        var next = library
        let id = next.record(capture.clip, ordered: ordered)
        if let destination {
            do { try next.addToProject([id], to: destination) }
            catch { notice = error.localizedDescription; return nil }
        }
        let expired = trim(&next, changed: [id])
        guard !sources.contains(where: { next.clips[$0] == nil }) else {
            notice = AppError.wouldRemoveSource.message
            return nil
        }
        let action: EditHistory.Action
        if expired.contains(id) { action = .discard }
        else if manual || destination != nil { action = .edit }
        else { action = .capture(next.clips[id] ?? capture.clip) }
        guard commit(next, payloads: [id: capture.payload], action: action, changedIDs: [id], expired: expired,
                     storage: limits.unpinnedBytes.map { ($0, sources) }), library.clips[id] != nil else { return nil }
        scheduleRecognition([id])
        return id
    }

    // Saving a draft is not a new clipboard event. Reuse an identical item without
    // changing its source, copy date, paste order or position in the project.
    func saveNewItem(_ capture: Capture, preserving sources: Set<UUID> = []) -> Bool {
        notice = nil
        let fingerprint = capture.clip.fingerprint
        let pinned = library.projects.first { $0.id == project }?.members.first { library.clips[$0]?.fingerprint == fingerprint }
        if let match = pinned.flatMap({ library.clips[$0] }) ?? library.matchingClip(fingerprint, ordered: ordered) {
            do { _ = try store.payload(for: match) }
            catch {
                notice = error.localizedDescription
                return false
            }
            var destination = project
            if let project {
                guard change({ try $0.addToProject([match.id], to: project) }) else { return false }
            } else if !match.inHistory {
                destination = library.projects.first { $0.members.contains(match.id) }?.id
            }
            reveal(match.id, in: destination)
            showConfirmation("Selected the existing item.")
            return true
        }
        guard let id = add(capture, to: project, manual: true, preserving: sources) else { return false }
        reveal(id, in: project)
        return true
    }

    @discardableResult
    func replace(_ id: UUID, with capture: Capture) -> Bool {
        guard let original = library.clips[id] else { return false }
        var edit = capture.clip
        edit.id = id
        edit.title = original.title
        edit.date = original.date
        edit.lastPasted = original.lastPasted
        edit.inHistory = original.inHistory
        edit.source = original.source
        var next = library
        next.clips[id] = edit
        guard commit(next, payloads: [id: capture.payload], changedIDs: [id]) else { return false }
        scheduleRecognition([id])
        return true
    }

    func rotate(_ id: UUID, _ direction: ImageRotation) async {
        guard rotating == nil, let clip = library.clips[id], clip.kind == .image else { return }
        rotating = id
        defer { rotating = nil }
        do {
            let png = try await direction.apply(to: reader.payload(for: clip))
            guard !Task.isCancelled, library.clips[id]?.fingerprint == clip.fingerprint else { return }
            let payload = Payload(items: [[Format(type: NSPasteboard.PasteboardType.png.rawValue, data: png)]])
            replace(id, with: Capture.describe(payload, source: .local))
        } catch {
            if !Task.isCancelled { notice = error.localizedDescription }
        }
    }

    private func shouldIndex(_ clip: Clip) -> Bool {
        (clip.kind == .image && indexImages) || (clip.kind == .pdf && indexPDFs)
    }

    private func scheduleRecognition(_ ids: some Sequence<UUID>) {
        let pending = ids.filter { id in
            guard let clip = library.clips[id] else { return false }
            return shouldIndex(clip) && clip.recognizedText.isEmpty
        }
        if !pending.isEmpty { mediaIndex.enqueue(pending, in: self) }
    }

    var unindexedMedia: [UUID] {
        ordered.compactMap { shouldIndex($0) && $0.recognizedText.isEmpty ? $0.id : nil }
    }

    var indexedMedia: Set<UUID> {
        Set(ordered.lazy.filter { !$0.recognizedText.isEmpty }.map(\.id))
    }

    @discardableResult
    func clearIndex(confirm: (Int) -> Bool) -> Bool {
        let ids = indexedMedia
        let reviewed = library
        guard !ids.isEmpty, confirm(ids.count) else { return false }
        guard indexedMedia == ids, ids.allSatisfy({ reviewed.clips[$0] == library.clips[$0] }) else {
            notice = "The index changed. Review the items again."
            return false
        }
        var next = library
        for id in ids { next.clips[id]?.recognizedText = "" }
        guard commit(next, action: .discard, changedIDs: ids) else { return false }
        if let heldDraft, !ids.isDisjoint(with: heldDraft.draft.ids) { self.heldDraft = nil }
        indexRevision += 1
        mediaIndex.stop()
        notice = nil
        return true
    }

    func recognize(_ id: UUID, extract: Bool) async {
        guard spaceRecovery == nil, let clip = library.clips[id], clip.supportsTextExtraction,
              extract || shouldIndex(clip) else { return }
        activeRecognitions += 1
        defer { activeRecognitions -= 1 }
        let revision = indexRevision
        let origin = project
        let initialCursor = cursor
        let initialFilter = filter
        let initialPresentation = presentation
        var text = clip.recognizedText
        if text.isEmpty {
            do { text = try await reader.payload(for: clip).readText(for: clip.kind) }
            catch {
                if extract && !Task.isCancelled { notice = error.localizedDescription }
                return
            }
            // A clear can remove the source from History while a pinned copy still exists.
            guard !Task.isCancelled, revision == indexRevision, let current = library.clips[id],
                  current.fingerprint == clip.fingerprint, current.inHistory == clip.inHistory,
                  extract || shouldIndex(clip) else { return }
            if !text.isEmpty {
                var indexed = library
                indexed.clips[id]?.recognizedText = text
                do {
                    try store.save(from: library, to: indexed, changedIDs: [id])
                    library = indexed
                    ordered = indexed.updatingOrder(ordered, changed: [id])
                    edits.updateMetadata([id], in: indexed) { saved, current in
                        if saved.fingerprint == current.fingerprint { saved.recognizedText = current.recognizedText }
                    }
                    refresh(changed: [id])
                } catch { notice = error.localizedDescription; return }
            }
        }
        guard extract else { return }
        guard !text.isEmpty else {
            notice = clip.kind == .pdf ? "No selectable text found in this PDF." : "No text found in this image."
            return
        }
        if let origin, !library.projects.contains(where: { $0.id == origin && $0.members.contains(id) }) { return }
        let stillViewing = project == origin && filter == initialFilter && cursor == initialCursor &&
            presentation == initialPresentation && draft == nil && projectPicker == nil
        if let new = add(.text(text), to: origin, manual: true, preserving: [id]) {
            if stillViewing {
                filter = Filter()
                select(new)
            }
            showConfirmation("Saved the extracted text as a new item.")
        }
    }

    @discardableResult
    func change(_ edit: (inout Library) throws -> Void) -> Bool {
        var next = library
        do { try edit(&next) }
        catch {
            notice = (error as? AppError)?.message ?? "Could not change the library."
            return false
        }
        let changed = next.changedClipIDs(since: library)
        guard !changed.isEmpty || next.projects != library.projects else { return true }
        return commit(next, changedIDs: changed)
    }

    @discardableResult
    func importProject(_ file: ProjectFile) -> Bool {
        var next = library
        var project = Project(name: file.availableName(in: library.projects), color: file.color)
        var payloads: [UUID: Payload] = [:]
        for capture in file.captures {
            // An import is independent of every other project, even on a second import.
            var clip = capture.clip
            clip.id = UUID()
            next.clips[clip.id] = clip
            payloads[clip.id] = capture.payload
            project.members.append(clip.id)
        }
        next.projects.append(project)
        guard commit(next, payloads: payloads, changedIDs: Set(payloads.keys)) else { return false }
        scheduleRecognition(project.members)
        show(project.id)
        showConfirmation("Project imported.")
        return true
    }

    func reclaimSpace() async throws -> Store.Usage {
        guard spaceRecovery == nil, !transferringProject, rotating == nil,
              mediaIndex.remaining == 0, activeRecognitions == 0 else {
            throw AppError("Wait for the current library operation to finish and try again.")
        }
        let task = Task { [store] in try await store.reclaimSpace() }
        spaceRecovery = task
        defer {
            skipPendingCopy(afterReclaim: true)
            spaceRecovery = nil
        }
        return try await task.value
    }

    func prune(clear: Bool = false) {
        if clear {
            clean(.clear(CleanupFilter())) { _ in true }
            return
        }
        guard let review = review(.limits(limits), at: Date()), !review.ids.isEmpty else { return }
        var next = library
        next.removeFromHistory(review.ids)
        commit(next, action: .automatic, changedIDs: [], expired: review.ids)
    }

    private func review(_ cleanup: HistoryCleanup, at now: Date, originalSelection: Set<UUID>? = nil) -> CleanupReview? {
        do {
            return try cleanup.review(in: library, ordered: ordered, store: store, at: now, originalSelection: originalSelection)
        } catch {
            notice = error.localizedDescription
            return nil
        }
    }

    @discardableResult
    func clean(_ cleanup: HistoryCleanup, confirm: (CleanupReview) -> Bool) -> Bool {
        let now = Date()
        guard let review = review(cleanup, at: now) else { return false }
        if !review.ids.isEmpty || (cleanup.clearsAll && (canUndo || canRedo || heldDraft != nil)) {
            let reviewed = library
            guard confirm(review) else { return false }
            // A new copy must survive a manual clear. New limits must still fit the reviewed list.
            guard let current = self.review(cleanup, at: now, originalSelection: review.ids) else { return false }
            guard current == review, review.ids.allSatisfy({ reviewed.clips[$0] == library.clips[$0] }) else {
                notice = "The items changed. Review the cleanup again."
                return false
            }
            if review.ids.isEmpty {
                objectWillChange.send()
                edits = EditHistory()
            } else {
                var next = library
                next.removeFromHistory(review.ids)
                guard commit(next, action: .discard, changedIDs: review.ids) else { return false }
            }
            if case .clear = cleanup { thumbnails.removeAllObjects() }
            if cleanup.discardsDraft(heldDraft, review: review) { heldDraft = nil }
        }
        if case .limits(let proposed) = cleanup { limits = proposed }
        if case .clear = cleanup { discardPendingSave() }
        return true
    }

    private func trim(_ next: inout Library, changed: Set<UUID>, cutoff: Date? = nil) -> Set<UUID> {
        let limit = limits.count ?? .max
        let updated = next.clips.count > limit ? next.updatingOrder(ordered, changed: changed) : nil
        return next.expire(before: cutoff ?? limits.cutoff(at: Date()), limit: limit, ordered: updated)
    }

    func undo() { restore(edits.undo, action: .undo) }
    func redo() { restore(edits.redo, action: .redo) }

    private func restore(_ step: EditHistory.Step?, action: EditHistory.Action) {
        guard let step else { return }
        var next = library
        step.restore(in: &next)
        // A deleted clip may have aged out while it was waiting in the undo history.
        let expired = trim(&next, changed: step.ids)
        let changed = step.ids.union(expired)
        notice = nil
        let restoreAction: EditHistory.Action = expired.isEmpty ? action : .restoreWithExpiry
        if commit(next, payloads: step.payloads, action: restoreAction, changedIDs: changed) {
            if !expired.isEmpty { notice = "Expired items were left out." }
            if !step.removed.isEmpty, let first = results.first(where: { step.removed.contains($0.id) }) {
                select(first.id)
                selection = step.removed.intersection(results.map(\.id))
            }
            scheduleRecognition(step.payloads.keys)
        }
    }

    @discardableResult
    private func commit(_ next: Library, payloads: [UUID: Payload] = [:], action: EditHistory.Action = .edit,
                        changedIDs: Set<UUID>, expired: Set<UUID> = [],
                        storage: (bytes: Int64, sources: Set<UUID>)? = nil) -> Bool {
        do {
            var next = next
            var changed = changedIDs.union(expired)
            var removed = changed.filter { next.clips[$0] == nil }
            var affected = removed.union(payloads.keys)
            var updatedEdits = edits
            updatedEdits.forgetExpired(expired, in: next)
            let limit = try updatedEdits.record(action, from: library, to: next, changed: changedIDs,
                                                replacing: affected, store: store)
            let edited = Set(payloads.keys.filter { id in
                library.clips[id] != nil && library.clips[id]?.fingerprint != next.clips[id]?.fingerprint
            })
            let discardsDraft = heldDraft?.losesSource(in: next, edited: edited) == true
            if let warning = action.warning(removed: removed.count, limit: limit, discardsDraft: discardsDraft) {
                let before = library
                guard confirmEdit?(warning) == true, !sessionInactive else { return false }
                // A modal alert can run the clipboard timer. Never overwrite a new copy.
                guard library == before else {
                    notice = "The library changed. Review the items and try again."
                    return false
                }
            }
            let newOrder = next.updatingOrder(ordered, changed: changed)
            let target = storage.map { StorageTarget(bytes: $0.bytes, ordered: newOrder, preserving: $0.sources) }
            let excess = try store.save(from: library, to: next, payloads: payloads, changedIDs: changed,
                                        storageTarget: target)
            if !excess.isEmpty {
                next.removeFromHistory(excess)
                updatedEdits.forgetExpired(excess, in: next)
                changed.formUnion(excess)
                removed.formUnion(excess)
                affected.formUnion(excess)
            }
            // A retry must never promote a changed clip or undo a later cleanup.
            if case .pasteOrder = pendingSave { notice = nil }
            edits = updatedEdits
            for id in affected { thumbnails.removeObject(forKey: id as NSUUID) }
            if mediaIndex.remaining > 0 {
                mediaIndex.forget(changed.filter { id in
                    next.clips[id] == nil || (library.clips[id]?.inHistory == true && next.clips[id]?.inHistory == false)
                })
            }
            // A text search across History already includes every project.
            // Changing a pin cannot change its matches unless we scoped the search.
            let scopeChanged = library.projects != next.projects &&
                (project != nil || filter.pinnedOnly || filter.search.usesProjects)
            library = next
            ordered = excess.isEmpty ? newOrder : newOrder.filter { !excess.contains($0.id) }
            if !removed.isEmpty || !edited.isEmpty {
                let count = stack.entries.count
                stack.forget(removed, edited: edited)
                if stack.entries.count < count {
                    // The next field can now be a different value.
                    stack.pause()
                    stackError = "A queued item is no longer available. Check the order when you resume."
                }
            }
            if let picker = projectPicker, !removed.isDisjoint(with: picker.selection) {
                projectPicker = nil
                notice = "A selected item expired or was deleted. Projects closed."
            }
            if let draft, !removed.isDisjoint(with: draft.ids) {
                self.draft = nil
                notice = "A source item expired or was deleted. Paste Special closed."
            }
            // A storage limit can remove more items during the save.
            if heldDraft?.losesSource(in: next, edited: edited) == true { heldDraft = nil }
            if let project, !library.projects.contains(where: { $0.id == project }) { self.project = nil }
            refresh(changed: changed, scopeChanged: scopeChanged)
            return true
        } catch {
            notice = error.localizedDescription
            return false
        }
    }

    func show(_ id: UUID?) {
        project = id
        if filter != Filter() { filter = Filter() } else { refresh(reset: true) }
    }

    func toggleList() {
        layout = layout == .list ? (defaults.bool(forKey: "compact") ? .compact : .cards) : .list
    }

    func reveal(_ id: UUID, in destination: UUID?) {
        show(destination)
        select(id)
    }

    func cycle(_ delta: Int) {
        let all = [nil] + library.projects.map { Optional($0.id) }
        let index = all.firstIndex(of: project) ?? 0
        show(all[(index + delta + all.count) % all.count])
    }

    private func cancelSearch() {
        searchTask?.cancel()
        searchTask = nil
        changesDuringSearch.removeAll()
    }

    private func startSearch() {
        cancelSearch()
        // Never allow a click or a shortcut to use the previous query's selection.
        display([], reset: true)
        searchTask = Task { [weak self, searchWorker, library, ordered, project, filter] in
            let matches = await searchWorker.results(in: library, ordered: ordered, project: project, filter: filter)
            guard !Task.isCancelled, let self else { return }
            self.searchTask = nil
            let changes = self.changesDuringSearch
            self.changesDuringSearch.removeAll()
            self.display(self.updatedMatches(matches, changed: changes), reset: true)
        }
    }

    // A shortcut can use the selection before the background search finishes.
    func finishSearch() {
        if isSearching { refresh(reset: true) }
    }

    // Keep the full search running in case the clipboard write fails.
    func selectionForPaste(at index: Int? = nil) -> [UUID] {
        if !isSearching {
            guard let index else { return selected }
            return results.indices.contains(index) ? [results[index].id] : []
        }
        let position = index ?? 0
        guard KeyChord.quickPasteKeys.indices.contains(position) else { return [] }
        let matches = library.results(project: project, filter: filter, ordered: ordered, limit: position + 1)
        guard matches.indices.contains(position) else {
            // Fewer matches than requested means the whole library was searched.
            cancelSearch()
            display(matches, reset: true)
            return []
        }
        return [matches[position].id]
    }

    func refreshTimeFilter(at now: Date) {
        guard !isSearching, let cutoff = filter.rollingCutoff(at: now),
              results.contains(where: { $0.date < cutoff }) else { return }
        display(results, reset: false, at: now)
    }

    private func refresh(reset: Bool = false, changed: Set<UUID> = [], scopeChanged: Bool = false) {
        // A different project can include items outside the original search.
        let sameScope = !reset && !scopeChanged && (filter.templatesOnly || !filter.search.isEmpty)
        if isSearching && !reset {
            // Restarting on every capture could keep the shelf empty for as
            // long as copies arrive faster than a full search.
            if sameScope { changesDuringSearch.formUnion(changed) }
            else { startSearch() }
            return
        }
        cancelSearch()
        if sameScope, changed.count < ordered.count, ClipMatcher.isLarge(ordered) {
            display(updatedMatches(results, changed: changed), reset: false)
        } else {
            display(library.results(project: project, filter: filter, ordered: ordered), reset: reset)
        }
    }

    private func updatedMatches(_ previous: [Clip], changed: Set<UUID>) -> [Clip] {
        guard !changed.isEmpty else { return previous }
        let updates = library.results(project: nil, filter: filter, ordered: changed.compactMap { library.clips[$0] })
        var matches = Set(previous.map(\.id)).subtracting(changed)
        matches.formUnion(updates.map(\.id))
        if let project {
            let members = library.projects.first { $0.id == project }?.members ?? []
            return members.compactMap { matches.contains($0) ? library.clips[$0] : nil }
        }
        return ordered.filter { matches.contains($0.id) }
    }

    private func display(_ matches: [Clip], reset: Bool, at now: Date = Date()) {
        let previous = results
        let previousSelection = selection
        // A clip can fall outside the time range while a search is running.
        if let cutoff = filter.rollingCutoff(at: now) { results = matches.filter { $0.date >= cutoff } }
        else { results = matches }
        if !reset {
            if project == nil && filter == Filter() {
                selection = selection.filter { library.clips[$0]?.inHistory == true }
            } else {
                selection.formIntersection(Set(results.map(\.id)))
            }
        }
        if reset || selection.isEmpty {
            // After a range is removed, select the item that fills its first slot.
            let first = reset ? 0 : previous.firstIndex { previousSelection.contains($0.id) } ?? 0
            let index = min(first, results.count - 1)
            cursor = index >= 0 && index < results.count ? results[index].id : nil
            selection = Set([cursor].compactMap { $0 })
            anchor = cursor
        } else if cursor.map(selection.contains) != true {
            cursor = selected.first
            anchor = cursor
        } else if anchor.map(selection.contains) != true {
            anchor = cursor
        }
    }

    struct ScrollTarget: Equatable {
        let id: UUID
        let position: Int?
    }

    var scrollTarget: ScrollTarget? {
        guard let cursor else { return nil }
        // The same item can move when switching projects, clearing a filter
        // or undoing a reorder. In History, a new copy must not pull the
        // shelf back to an old selection while the user is scrolling.
        let followPosition = project != nil || filter != Filter()
        return ScrollTarget(id: cursor, position: followPosition ? index(of: cursor) : nil)
    }

    private func index(of id: UUID?) -> Int? {
        guard let id else { return nil }
        let items = results
        return items.indices.first { items[$0].id == id }
    }

    func select(_ id: UUID, extend: Bool = false, toggle: Bool = false) {
        guard let end = index(of: id) else { return }
        if extend, let start = index(of: anchor) {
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
        let index = index(of: cursor) ?? 0
        select(results[max(0, min(results.count - 1, index + delta))].id, extend: extend)
    }

    func selectAll() { selection = Set(results.map(\.id)) }
}

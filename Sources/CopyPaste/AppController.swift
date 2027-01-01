import AppKit
import SwiftUI
import Carbon
import Combine

@MainActor
final class AppController: NSObject, NSApplicationDelegate, NSWindowDelegate {
    #if APP_UPDATES
    private var updates: AppUpdates?
    #endif
    private var status: NSStatusItem!
    private let shortcuts = Shortcuts()
    let directPasteSetup = DirectPasteSetup()
    private var timer: Timer?
    private var subscriptions = Set<AnyCancellable>()
    private var keyMonitor: Any?
    private var clickMonitor: Any?
    private var lastCheck = Date.distantPast
    private var lastCleanup = Date.distantPast
    private var target: NSRunningApplication?
    private(set) var shelfApp: Source = .local
    private var launchFiles: [URL] = []
    private var pendingPaste: Int?
    private var stackBusy = false
    private let wakeForSleep = [
        NSWorkspace.screensDidSleepNotification: NSWorkspace.screensDidWakeNotification,
        NSWorkspace.willSleepNotification: NSWorkspace.didWakeNotification,
        NSWorkspace.sessionDidResignActiveNotification: NSWorkspace.sessionDidBecomeActiveNotification
    ]
    private var waitingForWake = Set<Notification.Name>()
    private(set) var history: History!
    let panel = ShelfPanel()
    let drag = ClipDrag()
    weak var search: NSSearchField?
    var dialogOpen = false
    weak var pendingDecision: NSWindow?
    var preview: ShelfPanel? { panel.previewWindow }
    var stackPanel: NSPanel?
    var preferences: NSWindow?
    #if DEBUG
    private var smokeTest: SmokeTest?
    #endif

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if DEBUG
        if CommandLine.arguments.contains("--smoke-test") {
            do {
                let test = try SmokeTest()
                smokeTest = test
                history = test.history
                configurePanel()
                Task { await test.run(self) }
            } catch { print(error); exit(1) }
            return
        }
        #endif
        #if APP_UPDATES
        updates = AppUpdates()
        #endif
        do {
            history = try History(store: Store.local(), board: .general, defaults: .standard)
        } catch {
            let alert = NSAlert()
            alert.messageText = "CopyPaste couldn’t open your history."
            alert.informativeText = (error as? AppError)?.message ??
                "Check that you have free space and permission to save files on this Mac. Then reopen CopyPaste."
            alert.addButton(withTitle: "Quit")
            alert.runModal()
            NSApp.terminate(nil)
            return
        }
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = status.button {
            button.target = self
            button.action = #selector(statusClick)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        configurePanel()
        shortcuts.action = { [weak self] in self?.handleShortcut($0) }
        observeChanges()
        let timer = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        timer.tolerance = 0.035
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
        tick()
        observeActivity(in: NSWorkspace.shared.notificationCenter)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(applicationDeactivated(_:)),
            name: NSWorkspace.didDeactivateApplicationNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(reposition),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        if !launchFiles.isEmpty {
            let files = launchFiles
            launchFiles.removeAll()
            application(NSApp, open: files)
        } else if history.defaults.bool(forKey: DirectPasteSetup.pendingKey) {
            showDirectPasteSetup(.settings)
        } else if !history.defaults.bool(forKey: "welcomed") {
            history.defaults.set(true, forKey: "welcomed")
            if history.accessibilityAllowed { showPanel() }
            else { showDirectPasteSetup(.example) }
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        guard directPasteSetup.isVisible else { return }
        directPasteSetup.didBecomeActive()
        history.refreshPermissions()
    }

    func applicationWillTerminate(_ notification: Notification) {
        directPasteSetup.suspend()
    }

    @objc func showTutorial() { showDirectPasteSetup(.example) }

    func showDirectPasteSetup(_ step: DirectPasteSetupState.Step = .explanation) {
        guard !dialogOpen, !history.sessionInactive, history.spaceRecovery == nil else { return }
        let fromPreferences = preferences?.isVisible == true
        dismiss(keepingDraft: true)
        if fromPreferences { preferences?.close() }
        directPasteSetup.show(step, defaults: history.defaults) { [weak self] in
            guard let self, !self.directPasteSetup.isVisible else { return }
            self.history.refreshPermissions()
            if fromPreferences { self.showSettings(.general) }
            else { self.showPanel() }
        }
        updateStack()
    }

    #if APP_UPDATES
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard updates?.sessionInProgress == true, history != nil,
              history.pendingSave != nil || history.draft != nil || pendingPaste != nil || stackBusy || dialogOpen else {
            return .terminateNow
        }
        let alert = NSAlert()
        alert.messageText = "Finish the current task before updating."
        alert.informativeText = "Save or close the draft and finish the clipboard operation first."
        alert.runModal()
        return .terminateCancel
    }
    #endif

    private func configurePanel() {
        panel.delegate = self
        history.confirmEdit = { [weak self] warning in self?.confirmEdit(warning) ?? false }
        // Resizing redraws the hosting view. Wait until @Published has stored the new layout.
        history.$layout.combineLatest(history.$draft, history.$projectPicker).receive(on: RunLoop.main).sink { [weak self] _ in
            self?.positionShelf()
        }.store(in: &subscriptions)
        history.$stack.receive(on: RunLoop.main).sink { [weak self] _ in
            self?.updateStack()
        }.store(in: &subscriptions)
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.keyDown(event) == true ? nil : event
        }
    }

    private func observeChanges() {
        history.$paused.combineLatest(history.$resumeAt, history.$pendingSave).sink { [weak self] paused, resumeAt, pending in
            if let pending {
                self?.status.button?.image = NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: pending.warning)
                self?.status.button?.toolTip = "\(pending.warning). Open CopyPaste to try again."
                return
            }
            let name = paused ? "pause.circle" : "clipboard"
            self?.status.button?.image = NSImage(systemSymbolName: name, accessibilityDescription: "CopyPaste")
            let pause = resumeAt.map { "Paused until \($0.formatted(date: .omitted, time: .shortened))" } ?? "Paused"
            self?.status.button?.toolTip = paused ? "CopyPaste • \(pause)" : "CopyPaste • Right-click for options"
        }.store(in: &subscriptions)
    }

    private func tick() {
        guard !history.sessionInactive else { return }
        let now = Date()
        history.resumeIfDue(at: now)
        history.expireDraft(at: now)
        history.dismissConfirmation(ifDueBy: now)
        guard history.spaceRecovery == nil else { return }
        if now.timeIntervalSince(lastCheck) > 3 {
            if panel.isVisible || stackPanel?.isVisible == true || preferences?.isVisible == true || directPasteSetup.isVisible {
                history.refreshPermissions()
            }
            if directPasteSetup.isVisible { directPasteSetup.checkPermission() }
            if panel.isVisible { history.refreshTimeFilter(at: now) }
            checkShortcuts()
            updateStackShortcuts()
            lastCheck = now
        }
        if now.timeIntervalSince(lastCleanup) > 3600 {
            history.prune()
            lastCleanup = now
        }
        history.poll()
    }

    func checkShortcuts() {
        var unavailable: [Shortcut] = []
        for key in Shortcut.allCases where !key.isShelf && !key.requiresStack {
            guard let chord = history.bindings.active(key) else {
                shortcuts.remove(key)
                continue
            }
            if !shortcuts.register(key, chord) { unavailable.append(key) }
        }
        if history.unavailableShortcuts != unavailable { history.unavailableShortcuts = unavailable }
    }

    func setShortcut(_ shortcut: Shortcut, to chord: KeyChord?) {
        guard let updated = history.bindings.setting(shortcut, to: chord) else {
            history.shortcutError = "Choose a shortcut that CopyPaste doesn’t already use."
            return
        }
        // Check a custom stack chord now, but never claim ordinary paste from Settings.
        if !shortcut.isShelf, let chord, !chord.matches(.pasteNext) {
            guard shortcuts.register(shortcut, chord) else {
                history.shortcutError = "\(chord.label) is unavailable. Your previous shortcut is unchanged."
                return
            }
        }
        if shortcut.requiresStack { shortcuts.remove(shortcut) }
        history.bindings = updated
        stopRecording()
        if shortcut.isShelf { return }
        checkShortcuts()
        updateStackShortcuts()
    }

    func stopRecording() {
        if history.recordingShortcut != nil { history.recordingShortcut = nil }
        if history.shortcutError != nil { history.shortcutError = nil }
    }

    func handleShortcut(_ key: Shortcut) {
        guard !key.isShelf, !dialogOpen, !history.sessionInactive, let chord = history.bindings.active(key) else { return }
        if let recording = history.recordingShortcut {
            setShortcut(recording, to: chord)
            return
        }
        if chord.isFindPrevious, let finder = history.draft?.finder, finder.visible {
            finder.find(backwards: true)
            return
        }
        if chord.isFillFields, history.draft != nil {
            fillDraftFields()
            return
        }
        if (history.draft != nil || history.projectPicker != nil) && key != .panel && key != .pause { return }
        switch key {
        case .panel: toggle()
        case .stack:
            if panel.isVisible {
                enqueue(history.selectionForPaste())
            } else if preferences?.isVisible != true {
                let source = NSWorkspace.shared.frontmostApplication
                startStack()
                if history.stack.state == .collecting, !history.paused, canSendShortcut(to: source) {
                    _ = DirectPaste.send(to: source, key: kVK_ANSI_C)
                }
            }
        case .next:
            if let next = history.stack.entries.first { pasteStack(next.id, shortcut: chord) }
        case .all: pasteStack(nil, shortcut: chord)
        case .pause: togglePause()
        default: break
        }
    }

    @objc func statusClick() {
        guard !dialogOpen, !history.sessionInactive else { return }
        if NSApp.currentEvent?.type == .rightMouseUp || NSApp.currentEvent?.modifierFlags.contains(.control) == true {
            status.menu = statusMenu()
            status.button?.performClick(nil)
            status.menu = nil
        } else { toggle() }
    }

    func statusMenu() -> NSMenu {
        let menu = NSMenu()
        func add(_ title: String, _ action: Selector) {
            menu.addItem(withTitle: title, action: action, keyEquivalent: "").target = self
        }
        add("Show CopyPaste", #selector(showPanel))
        if !history.unavailableShortcuts.isEmpty {
            add("Change Unavailable Shortcuts…", #selector(shortcutSettings))
        }
        menu.addItem(.separator())
        if let date = history.resumeAt {
            menu.addItem(withTitle: "Paused until \(date.formatted(date: .omitted, time: .shortened))",
                         action: nil, keyEquivalent: "")
        }
        add(history.paused ? "Resume History" : "Pause History", #selector(togglePause))
        if !history.paused {
            let choices = NSMenu()
            for duration in PauseDuration.allCases {
                let item = choices.addItem(withTitle: duration.title, action: #selector(pauseTemporarily(_:)), keyEquivalent: "")
                item.tag = duration.rawValue
                item.target = self
            }
            menu.addItem(withTitle: "Pause For", action: nil, keyEquivalent: "").submenu = choices
        }
        if history.stack.state == .closed {
            add("Start Stack", #selector(showStack))
        } else {
            add(history.stack.state == .paused ? "Resume Stack" : "Pause Stack", #selector(toggleStackPause))
            add("End Stack", #selector(endStack))
        }
        menu.addItem(.separator())
        add("Settings…", #selector(settings))
        add("CopyPaste Tutorial…", #selector(showTutorial))
        #if APP_UPDATES
        if let updates { menu.addItem(updates.menuItem()) }
        #endif
        add("Quit CopyPaste", #selector(quit))
        return menu
    }

    @objc private func shortcutSettings() { showSettings(.shortcuts) }

    @objc private func pauseTemporarily(_ item: NSMenuItem) {
        if let duration = PauseDuration(rawValue: item.tag) { history.pause(for: duration) }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showPanel()
        return true
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        // Finder can deliver the file before the library has opened.
        guard history != nil else { launchFiles += urls; return }
        guard !history.sessionInactive else { return }
        let presentation = history.presentation
        Task {
            guard history.presentation == presentation else { return }
            await openProjectFiles(urls)
        }
    }

    func positionShelf() {
        let layout = history.activeLayout
        panel.position(layout: layout, preferredHeight: history.defaults.double(forKey: layout.heightKey))
    }

    func resizeShelf(by delta: CGFloat) {
        let layout = history.activeLayout
        let height = panel.frame.height
        panel.position(layout: layout, preferredHeight: delta == 0 ? 0 : height + delta)
        guard delta == 0 || panel.frame.height != height else { return }
        history.defaults.set(delta == 0 ? 0 : panel.frame.height, forKey: layout.heightKey)
    }

    @objc private func reposition() {
        if panel.isVisible { positionShelf() }
        if stackPanel?.isVisible == true { showStackPanel() }
    }

    func observeActivity(in center: NotificationCenter) {
        for (sleep, wake) in wakeForSleep {
            for name in [sleep, wake] {
                center.addObserver(self, selector: #selector(activityChanged(_:)), name: name, object: nil)
            }
        }
    }

    @objc func activityChanged(_ notification: Notification) {
        // A Mac can wake while the displays or the user's session are still inactive.
        if let wake = wakeForSleep[notification.name] {
            waitingForWake.insert(wake)
        } else {
            waitingForWake.remove(notification.name)
        }
        let inactive = !waitingForWake.isEmpty
        guard history.sessionInactive != inactive else { return }
        history.sessionInactive = inactive
        guard inactive else { updateStack(); return }
        pendingPaste = nil
        directPasteSetup.suspend()
        history.presentation += 1
        history.heldDraft = nil
        history.stack.pause()
        stopRecording()
        dismiss()
        updateStack()
        cancelPendingDecision()
    }

    @objc func applicationDeactivated(_ notification: Notification) {
        guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
        history.poll(leaving: Source(app))
    }

    @objc func quit() { NSApp.terminate(nil) }
    @objc func togglePause() { history.paused.toggle() }
    func toggle() { panel.isVisible ? dismiss(keepingDraft: true) : showPanel() }

    @objc func showPanel() { presentShelf(in: nil) }

    private func collectBeforeOpening() -> Bool {
        guard !history.sessionInactive else { return false }
        let presentation = history.presentation
        history.poll()
        // A clipboard provider can run the event loop. Do not reopen an old
        // request after sleep or another shelf presentation.
        return history.presentation == presentation
    }

    func presentShelf(in project: UUID?) {
        guard history != nil, !dialogOpen, !history.sessionInactive else { return }
        if directPasteSetup.isVisible {
            directPasteSetup.focus()
            return
        }
        pendingPaste = nil
        history.expireDraft(at: Date())
        if panel.isVisible, history.draft != nil || history.projectPicker != nil {
            panel.makeKeyAndOrderFront(nil)
            return
        }
        if preferences?.isVisible == true { preferences?.close() }
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            guard let self, !self.dialogOpen else { return }
            self.dismiss(keepingDraft: true)
        }
        target = NSWorkspace.shared.frontmostApplication
        shelfApp = target == .current ? .local : Source(target)
        history.refreshPermissions()
        // A fast open and Return can beat the clipboard timer. Select the
        // newest copy before the shelf starts preserving its selection.
        guard collectBeforeOpening() else { return }
        history.show(project ?? history.openingProject(for: shelfApp))
        history.presentation += 1
        positionShelf()
        if !panel.isVisible { panel.contentView = NSHostingView(rootView: Shelf(history: history, app: self)) }
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(nil)
        updateStack()
    }

    func dismiss(keepingDraft: Bool = false) {
        history.dismissConfirmation()
        // Avoid searching a closed shelf again on every new clipboard change.
        if history.filter != Filter() { history.filter = Filter() }
        if history.projectPicker != nil { closeProjects() }
        if history.draft != nil {
            panel.makeFirstResponder(nil)
            if keepingDraft { history.holdDraft() }
            else { history.draft = nil }
        }
        closePreview(restoreFocus: false)
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor); self.clickMonitor = nil }
        target = nil
        shelfApp = .local
        // AppKit can order the panel out before it resigns key. Release
        // the editor and stop hidden previews in both cases.
        guard panel.isVisible || panel.contentView != nil else { return }
        if panel.isVisible { panel.orderOut(nil) }
        panel.contentView = nil
        updateStack()
    }

    func windowDidResignKey(_ notification: Notification) {
        if notification.object as? NSWindow === preferences { stopRecording() }
        guard notification.object as? NSWindow === panel, !dialogOpen else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.panel.isKeyWindow, !self.dialogOpen, self.preview == nil else { return }
            self.dismiss(keepingDraft: true)
        }
    }

    private func canSendShortcut(to destination: NSRunningApplication?) -> Bool {
        guard !history.copyOnlyMode else { return false }
        #if DEBUG
        if let smokeTest {
            return smokeTest.receiverPID != nil && destination?.processIdentifier == smokeTest.receiverPID
        }
        #endif
        return true
    }

    var shelfFormat: PasteFormat { history.usesPlainText(in: shelfApp) ? .plain : .original }

    func paste(_ ids: [UUID], format: PasteFormat = .automatic, copyOnly: Bool = false, asText text: String? = nil,
               stackEntries: Set<UUID> = []) {
        guard !history.isSearching else { return }
        submitPaste(ids, format: format, copyOnly: copyOnly, asText: text, stackEntries: stackEntries)
    }

    @discardableResult
    func pasteSelection(at index: Int? = nil, format: PasteFormat) -> Bool {
        let ids = history.selectionForPaste(at: index)
        guard !ids.isEmpty else { return false }
        submitPaste(ids, format: format, copyOnly: false, asText: nil, stackEntries: [])
        return true
    }

    private func submitPaste(_ ids: [UUID], format: PasteFormat, copyOnly: Bool, asText text: String?,
                             stackEntries: Set<UUID>) {
        // Explicit Copy keeps the original formats. In Copy Only mode the usual
        // paste actions still prepare text for the app that opened the shelf.
        let asPlainText = format == .plain || (format == .automatic && !copyOnly && shelfFormat == .plain)
        let copy = copyOnly || history.copyOnlyMode
        guard let version = history.write(ids, plain: asPlainText, copyOnly: copy, asText: text) else { return }
        let destination = target
        if copy && !stackEntries.isEmpty { history.stack.consume(stackEntries) }
        // Keep the stack shortcut out of the way until the destination receives this paste.
        pendingPaste = !copy && canSendShortcut(to: destination) ? version : nil
        dismiss()
        if copy && !copyOnly { copiedNotice() }
        guard pendingPaste == version else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.07) { [weak self] in
            guard let self, self.pendingPaste == version else { return }
            self.pendingPaste = nil
            defer { self.updateStackShortcuts() }
            guard self.history.board.changeCount == version, !self.panel.isVisible else { return }
            if self.canSendShortcut(to: destination) && DirectPaste.send(to: destination) {
                if !stackEntries.isEmpty { self.history.stack.consume(stackEntries) }
            } else {
                self.history.stack.pause()
                self.copiedNotice()
            }
        }
    }

    private func copiedNotice() {
        guard status != nil else { return }
        status.button?.title = " ⌘V"
        status.length = NSStatusItem.variableLength
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            self?.status.button?.title = ""
            self?.status.length = NSStatusItem.squareLength
        }
    }

    func updateStack() {
        updateStackShortcuts()
        showStackPanel()
    }

    var canShowStack: Bool {
        !history.sessionInactive && history.stack.state != .closed && !panel.isVisible && !dialogOpen
            && !directPasteSetup.isVisible && preferences?.isVisible != true
    }

    private var stackReady: Bool {
        canShowStack && pendingPaste == nil && !stackBusy && history.stack.state == .collecting && !history.stack.entries.isEmpty
    }

    private func updateStackShortcuts() {
        #if DEBUG
        if smokeTest != nil { return }
        #endif
        let ready = stackReady && !history.copyOnlyMode && DirectPaste.enabled
        var available: [Shortcut: KeyChord] = [:]
        for key in Shortcut.allCases where key.requiresStack {
            guard ready, let chord = history.bindings.active(key), !(key == .next && history.useClipboardForPasteKey) else {
                shortcuts.remove(key)
                continue
            }
            if shortcuts.register(key, chord) { available[key] = chord }
        }
        if history.stackShortcuts != available { history.stackShortcuts = available }
    }

    func enqueue(_ ids: [UUID], keepSearching: Bool = false) {
        guard history.prepareStackAddition(ids) else { return }
        history.stack.add(ids, undoable: true)
        if keepSearching {
            closePreview()
            search?.selectText(nil)
        } else {
            dismiss()
        }
    }

    private func startStack() {
        // Keep copies made before Start or Resume out of the queue.
        let collecting = history.stack.state == .collecting
        guard collectBeforeOpening() else { return }
        if !collecting { history.stack.start() }
    }

    @objc func showStack() {
        if history.stack.state == .closed { startStack() }
        dismiss(keepingDraft: true)
        updateStack()
    }

    @objc func toggleStackPause() {
        if history.stack.state == .paused { startStack() }
        else { history.stack.pause() }
        updateStack()
    }

    @objc func endStack() {
        history.stack.end()
        updateStack()
    }

    func pasteStack(_ entryID: UUID?, shortcut: KeyChord? = nil) {
        guard stackReady else { return }
        history.refreshPermissions()
        let direct = history.directPasteEnabled
        // A registered key can arrive after access was revoked. Only a
        // deliberate click may take an item without sending the paste.
        if shortcut != nil && !direct {
            updateStackShortcuts()
            return
        }
        let destination = NSWorkspace.shared.frontmostApplication
        guard !direct || canSendShortcut(to: destination) else { return }
        stackBusy = true
        updateStackShortcuts()
        guard direct else {
            if history.takeFromStack(entryID, destination: Source(destination)) { copiedNotice() }
            stackBusy = false
            updateStack()
            return
        }
        let sent = history.takeFromStack(entryID, viaPasteKey: shortcut == .pasteNext, destination: Source(destination)) {
            self.canSendShortcut(to: destination) && DirectPaste.send(to: destination)
        }
        if !sent && history.stack.state == .paused && history.stackError == nil { copiedNotice() }
        // Only a posted key needs time to reach the destination before the next write.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            self?.stackBusy = false
            self?.updateStack()
        }
    }
}

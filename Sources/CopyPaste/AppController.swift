import AppKit
import SwiftUI
import Carbon
import Combine

@MainActor
final class AppController: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var status: NSStatusItem!
    private let shortcuts = Shortcuts()
    private var timer: Timer?
    private var subscriptions = Set<AnyCancellable>()
    private var keyMonitor: Any?
    private var clickMonitor: Any?
    private var lastCheck = Date.distantPast
    private var lastCleanup = Date.distantPast
    private var target: NSRunningApplication?
    private var stackBusy = false
    private(set) var history: History!
    let panel = ShelfPanel()
    weak var search: NSSearchField?
    var dialogOpen = false
    var preview: NSPanel?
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
        do {
            history = try History(store: Store.local(), board: .general, defaults: .standard)
        } catch {
            NSAlert(error: error).runModal()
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
        shortcuts.action = { [weak self] in self?.handle($0) }
        observeChanges()
        let timer = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        timer.tolerance = 0.035
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
        tick()
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(screenChanged),
            name: NSWorkspace.screensDidSleepNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(reposition),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        if !history.defaults.bool(forKey: "welcomed") {
            history.defaults.set(true, forKey: "welcomed")
            showPanel()
        }
    }

    private func configurePanel() {
        panel.delegate = self
        // Resizing redraws the hosting view. Wait until @Published has stored the new layout.
        history.$layout.combineLatest(history.$draft).receive(on: RunLoop.main).sink { [weak self] _, _ in
            self?.positionShelf()
        }.store(in: &subscriptions)
        panel.contentView = NSHostingView(rootView: Shelf(history: history, app: self))
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.keyDown(event) == true ? nil : event
        }
    }

    private func observeChanges() {
        history.$paused.combineLatest(history.$resumeAt).sink { [weak self] paused, resumeAt in
            let name = paused ? "pause.circle" : "clipboard"
            self?.status.button?.image = NSImage(systemSymbolName: name, accessibilityDescription: "CopyPaste")
            let pause = resumeAt.map { "Paused until \($0.formatted(date: .omitted, time: .shortened))" } ?? "Paused"
            self?.status.button?.toolTip = paused ? "CopyPaste • \(pause)" : "CopyPaste • Right-click for options"
        }.store(in: &subscriptions)
        history.$stack.combineLatest(history.$collecting).receive(on: RunLoop.main).sink { [weak self] _, _ in
            self?.updateStack()
        }.store(in: &subscriptions)
    }

    private func tick() {
        let now = Date()
        history.resumeIfDue(at: now)
        if now.timeIntervalSince(lastCheck) > 3 {
            checkShortcuts()
            lastCheck = now
        }
        if now.timeIntervalSince(lastCleanup) > 3600 {
            history.prune()
            lastCleanup = now
        }
        guard history.board.changeCount != lastPoll else { return }
        lastPoll = history.board.changeCount
        let app = NSWorkspace.shared.frontmostApplication
        let source = Source(name: app?.localizedName ?? "Unknown", bundleID: app?.bundleIdentifier ?? "")
        history.poll(source: source)
    }
    private var lastPoll = -1

    func checkShortcuts() {
        let bindings = history.bindings
        let installed = shortcuts.register(.panel, bindings.panel)
        let stack = shortcuts.register(.stack, bindings.stack)
        let unavailable = [installed ? nil : bindings.panel.label, stack ? nil : bindings.stack.label].compactMap { $0 }
        let warning = unavailable.isEmpty ? nil :
            "Can’t use \(unavailable.joined(separator: " or ")). CopyPaste will retry."
        if history.shortcutWarning != warning { history.shortcutWarning = warning }
    }

    func setShortcut(_ shortcut: Shortcut, to chord: KeyChord) {
        guard shortcut == .panel || shortcut == .stack else { return }
        let other = shortcut == .panel ? history.bindings.stack : history.bindings.panel
        guard chord.isValid, !chord.matches(other), !chord.reservedByShelf else {
            history.shortcutError = "Choose a shortcut that CopyPaste doesn’t already use."
            return
        }
        guard shortcuts.register(shortcut, chord) else {
            history.shortcutError = "\(chord.label) is unavailable. Your previous shortcut is unchanged."
            return
        }
        if shortcut == .panel { history.bindings.panel = chord }
        else { history.bindings.stack = chord }
        stopRecording()
        checkShortcuts()
    }

    func stopRecording() {
        if history.recordingShortcut != nil { history.recordingShortcut = nil }
        if history.shortcutError != nil { history.shortcutError = nil }
    }

    private func handle(_ key: Shortcut) {
        guard !dialogOpen else { return }
        if let recording = history.recordingShortcut, key == .panel || key == .stack {
            setShortcut(recording, to: key == .panel ? history.bindings.panel : history.bindings.stack)
            return
        }
        if history.draft != nil && key != .panel { return }
        switch key {
        case .panel: toggle()
        case .stack:
            if panel.isVisible { enqueue(history.selected) }
            else {
                history.collecting = true
                if !DirectPaste.send(to: NSWorkspace.shared.frontmostApplication, key: kVK_ANSI_C) {
                    history.notice = "Copy items with ⌘C to add them to the stack."
                }
            }
        case .next: pasteStack(at: 0)
        case .all: pasteStack(at: nil)
        }
    }

    @objc func statusClick() {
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
        add(history.collecting ? "End Stack" : "Start Stack", #selector(toggleStack))
        menu.addItem(.separator())
        add("Settings…", #selector(settings))
        add("Quit CopyPaste", #selector(quit))
        return menu
    }

    @objc private func pauseTemporarily(_ item: NSMenuItem) {
        if let duration = PauseDuration(rawValue: item.tag) { history.pause(for: duration) }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showPanel()
        return true
    }

    private func positionShelf() {
        panel.position(layout: history.draft == nil ? history.layout : .list,
                       listHeight: history.defaults.double(forKey: "listHeight"))
    }

    @objc private func reposition() {
        if panel.isVisible { positionShelf() }
    }

    @objc private func screenChanged() {
        dismiss()
        stackPanel?.orderOut(nil)
        if history.collecting { toggleStack() }
    }

    @objc func quit() { NSApp.terminate(nil) }
    @objc func togglePause() { history.paused.toggle() }
    func toggle() { panel.isVisible ? dismiss() : showPanel() }

    @objc func showPanel() {
        guard history != nil, !dialogOpen else { return }
        preferences?.orderOut(nil)
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            guard let self, !self.dialogOpen else { return }
            self.dismiss()
        }
        target = NSWorkspace.shared.frontmostApplication
        history.show(nil)
        history.presentation += 1
        positionShelf()
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(nil)
        updateStack()
    }

    func dismiss() {
        if history.draft != nil { cancelDraft() }
        preview?.orderOut(nil)
        preview = nil
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor); self.clickMonitor = nil }
        guard panel.isVisible else { return }
        panel.orderOut(nil)
        updateStack()
    }

    func windowDidResignKey(_ notification: Notification) {
        if notification.object as? NSWindow === preferences { stopRecording() }
        guard notification.object as? NSWindow === panel, !dialogOpen else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.panel.isKeyWindow, !self.dialogOpen, self.preview == nil else { return }
            self.dismiss()
        }
    }

    func paste(_ ids: [UUID], plain: Bool = false, copyOnly: Bool = false, asText text: String? = nil) {
        let asPlainText = plain || (!copyOnly && history.plainByDefault)
        guard let version = history.write(ids, plain: asPlainText, copyOnly: copyOnly, asText: text) else { return }
        let destination = target
        dismiss()
        #if DEBUG
        if let smokeTest, destination?.processIdentifier != smokeTest.receiverPID || smokeTest.receiverPID == nil { return }
        #endif
        guard !copyOnly else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.07) { [weak self] in
            guard let self, self.history.board.changeCount == version, !self.panel.isVisible else { return }
            if !DirectPaste.send(to: destination) { self.copiedNotice() }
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
        guard !stackBusy else { return }
        let active = !history.stack.isEmpty && !panel.isVisible && !dialogOpen && preferences?.isVisible != true
        if active && DirectPaste.enabled {
            if !shortcuts.register(.next, key: kVK_ANSI_V, modifiers: cmdKey) {
                history.notice = "⌘V is unavailable. Double-click a stack item instead."
            }
            _ = shortcuts.register(.all, .pasteAll)
        } else {
            shortcuts.remove(.next)
            shortcuts.remove(.all)
        }
        showStackPanel()
    }

    func enqueue(_ ids: [UUID]) {
        history.stack.append(contentsOf: ids)
        history.collecting = true
        dismiss()
    }

    @objc func toggleStack() {
        if history.collecting { history.stack = [] }
        history.collecting.toggle()
        dismiss()
    }

    func pasteStack(at index: Int?) {
        guard !stackBusy, !history.stack.isEmpty else { return }
        if let index, !history.stack.indices.contains(index) { return }
        let ids = index.map { [history.stack[$0]] } ?? history.stack
        let destination = NSWorkspace.shared.frontmostApplication
        let copyOnly = !DirectPaste.enabled
        guard let version = history.write(ids, plain: history.plainByDefault, copyOnly: copyOnly),
              history.board.changeCount == version else { return }
        stackBusy = true
        shortcuts.remove(.next)
        if copyOnly || !DirectPaste.send(to: destination) { copiedNotice() }
        if let index { history.stack.remove(at: index) } else { history.stack = [] }
        if history.stack.isEmpty { history.collecting = false }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            self?.stackBusy = false
            self?.updateStack()
        }
    }
}

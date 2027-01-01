import AppKit
import SwiftUI
import ServiceManagement

extension AppController {
    @objc func settings() { showSettings(.general) }

    func showSettings(_ tab: Preferences.Tab) {
        guard !dialogOpen, !history.sessionInactive else { return }
        if directPasteSetup.isVisible {
            directPasteSetup.focus()
            return
        }
        dismiss(keepingDraft: true)
        history.refreshPermissions()
        if preferences == nil {
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: Preferences.size),
                                  styleMask: [.titled, .closable], backing: .buffered, defer: false)
            window.title = "CopyPaste Settings"
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            preferences = window
        }
        preferences?.contentView = NSHostingView(rootView: Preferences(history: history, app: self, tab: tab))
        NSApp.activate()
        preferences?.makeKeyAndOrderFront(nil)
        updateStack()
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        sender !== preferences || history.spaceRecovery == nil
    }

    func windowWillClose(_ notification: Notification) {
        if notification.object as? NSWindow === preferences {
            stopRecording()
            // The History tab observes every capture while its view is attached.
            preferences?.contentView = nil
            DispatchQueue.main.async { [weak self] in self?.updateStack() }
        }
    }

    func chooseExcludedApp() {
        let picker = NSOpenPanel()
        picker.directoryURL = URL(fileURLWithPath: "/Applications")
        picker.allowedContentTypes = [.applicationBundle]
        picker.prompt = "Ignore App"
        let response = withDialog(picker) { picker.runModal() }
        guard response == .OK, let url = picker.url, let id = Bundle(url: url)?.bundleIdentifier,
              !Source.isListed(id, in: history.excluded) else { return }
        history.excluded.append(id)
    }

    func ignoreSource(_ source: Source) {
        guard !source.bundleID.isEmpty, source.bundleID != Source.local.bundleID,
              !Source.isListed(source.bundleID, in: history.excluded) else { return }
        let message = "Existing items will stay in your library. You can resume saving copies from this app in Settings → Privacy."
        if prompt("Ignore future copies from \(source.name)?", message: message, action: "Ignore App") {
            history.excluded.append(source.bundleID)
        }
    }
}

struct ClipboardAccessHelp: View {
    private static let settings = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.systempreferences")

    var body: some View {
        Text("Allow CopyPaste in System Settings → Privacy & Security → Paste from Other Apps. Then copy something new.")
            .foregroundStyle(.secondary)
        if let settings = Self.settings {
            Button("Open System Settings…") { NSWorkspace.shared.open(settings) }
        }
    }
}

struct Preferences: View {
    static let size = NSSize(width: 520, height: 550)
    enum Tab { case general, history, privacy, shortcuts }
    private enum ShortcutPage { case global, shelf, reference }

    @ObservedObject var history: History
    let app: AppController
    @State var tab: Tab
    @State private var launch = false
    @State private var error: String?
    @State private var shortcutPage = ShortcutPage.global

    var body: some View {
        TabView(selection: $tab) {
            general.tabItem { Label("General", systemImage: "gearshape") }.tag(Tab.general)
            HistorySettings(history: history, app: app)
                .tabItem { Label("History", systemImage: "clock.arrow.circlepath") }.tag(Tab.history)
            privacy.tabItem { Label("Privacy", systemImage: "hand.raised") }.tag(Tab.privacy)
            keyboard.tabItem { Label("Shortcuts", systemImage: "keyboard") }.tag(Tab.shortcuts)
        }
        .padding(16).frame(width: Self.size.width, height: Self.size.height)
        .disabled(history.spaceRecovery != nil)
        .overlay {
            if let task = history.spaceRecovery {
                VStack(spacing: 14) {
                    ProgressView().controlSize(.small)
                    Text("Reclaiming space…").font(.headline)
                    Text("Clipboard capture is paused.").foregroundStyle(.secondary)
                    Button("Cancel") { task.cancel() }.keyboardShortcut(.cancelAction)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(nsColor: .windowBackgroundColor))
            }
        }
        .onAppear {
            launch = SMAppService.mainApp.status == .enabled
        }
    }

    private var general: some View {
        Form {
            Section {
                Toggle("Open CopyPaste at login", isOn: Binding(get: { launch }, set: { enabled in
                    do {
                        if enabled { try SMAppService.mainApp.register() }
                        else { try SMAppService.mainApp.unregister() }
                        launch = SMAppService.mainApp.status == .enabled
                        error = launch == enabled ? nil : "Check Login Items in System Settings."
                    } catch { self.error = "Could not change Open at Login. Check Login Items in System Settings." }
                }))
                if let error { Text(error).foregroundStyle(.red) }
                Picker("Shelf layout", selection: $history.layout) {
                    ForEach(ShelfLayout.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                Toggle("Use plain text by default", isOn: $history.plainByDefault)
                    .help("To use a different format in one app, open the shelf there and choose More options.")
                if !history.appFormats.isEmpty {
                    LabeledContent("Text format by app") {
                        let count = history.appFormats.count
                        Menu(count == 1 ? "1 app" : "\(count.formatted()) apps") {
                            ForEach(Source.options(history.appFormats.map(\.app)), id: \.source.bundleID) { destination, title in
                                AppFormatMenu(title: title, destination: destination, history: history)
                            }
                        }
                        .fixedSize()
                    }
                }
            }
            Section("History") {
                HStack {
                    Text("Set limits or clear copies by time, app, type or size.")
                    Spacer()
                    Button("Manage History…") { tab = .history }
                }
            }
            Section("Return or double-click") {
                Picker("When choosing an item", selection: $history.copyOnlyMode) {
                    Text("Direct Paste").tag(false)
                    Text("Copy Only").tag(true)
                }
                .labelsHidden().pickerStyle(.segmented)
                if history.copyOnlyMode {
                    Text("Use ⌘V in the destination app. Items keep their place in History. CopyPaste sends no keys to other apps.")
                } else if history.accessibilityAllowed {
                    Label("Ready to paste into the active app", systemImage: "checkmark.circle")
                } else {
                    Text("Allow Accessibility access to paste into the active app. Until then, press ⌘V after choosing an item.")
                    Button("Enable Direct Paste…") { app.showDirectPasteSetup() }
                }
            }
        }.formStyle(.grouped)
    }

    private var privacy: some View {
        Form {
            Section {
                Toggle("Pause clipboard history", isOn: $history.paused)
                if let date = history.resumeAt {
                    HStack {
                        Text("History resumes at \(date.formatted(date: .omitted, time: .shortened)).")
                        Spacer()
                        Button("Stay Paused") { history.pause(for: nil) }
                    }
                }
                Text("History stays in your local user account. CopyPaste ignores concealed, transient and remote copies and common password managers.")
                    .foregroundStyle(.secondary)
                if history.clipboardAccessDenied {
                    Label("Clipboard access is off", systemImage: "lock").foregroundStyle(.orange)
                    ClipboardAccessHelp()
                }
            }
            MediaIndexSettings(history: history, index: history.mediaIndex, app: app)
            Section("Ignore copies from these apps") {
                ForEach(history.excluded, id: \.self) { id in
                    HStack {
                        if let icon = AppIcons.shared.icon(id) { Image(nsImage: icon).resizable().frame(width: 20, height: 20) }
                        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
                            Text(url.deletingPathExtension().lastPathComponent).help(id)
                        } else { Text(id) }
                        Spacer()
                        Button { history.excluded.removeAll { $0 == id } } label: { Image(systemName: "minus.circle") }
                            .accessibilityLabel("Resume saving copies from \(id)")
                            .help("Resume saving copies from \(id)")
                    }
                }
                Button("Add App…") { app.chooseExcludedApp() }
            }
        }.formStyle(.grouped)
    }

    private func shortcutRow(_ key: Shortcut) -> some View {
        let chord = history.bindings[key]
        let enabled = history.bindings.active(key) != nil
        return LabeledContent {
            if history.recordingShortcut == key {
                Text("Press keys…").foregroundStyle(Color.accentColor)
                Button("Cancel") { app.stopRecording() }
            } else {
                Button {
                    history.shortcutError = nil
                    history.recordingShortcut = key
                } label: {
                    Text(chord.label).foregroundStyle(enabled ? .primary : .secondary).frame(minWidth: 75)
                }
                .accessibilityLabel("Change \(key.title) shortcut, currently \(chord.label)")
                .help("Click to record a shortcut")
                Menu {
                    Button("Use \(key.standard.label)") { app.setShortcut(key, to: key.standard) }
                    if key == .panel {
                        Button("Use \(KeyChord.alternate.label)") { app.setShortcut(key, to: .alternate) }
                    }
                } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel("Presets for \(key.title)")
                Toggle("Enable \(key.title)", isOn: Binding(get: { enabled }, set: { on in
                    app.setShortcut(key, to: on ? chord : nil)
                })).toggleStyle(.switch).labelsHidden().controlSize(.small)
            }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(key.title)
                if history.unavailableShortcuts.contains(key) {
                    Label("Unavailable", systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(.orange)
                }
            }
        }
    }

    private var keyboard: some View {
        VStack(spacing: 4) {
            Picker("Shortcuts", selection: $shortcutPage) {
                Text("Global").tag(ShortcutPage.global)
                Text("On the Shelf").tag(ShortcutPage.shelf)
                Text("Reference").tag(ShortcutPage.reference)
            }
            .labelsHidden().pickerStyle(.segmented).padding(.horizontal, 20)
            .onChange(of: shortcutPage) { app.stopRecording() }
            Form {
                switch shortcutPage {
                case .global:
                    Section("In any app") {
                        shortcutRow(.panel)
                        if let suggestion = history.suggestedShelfShortcut {
                            HStack {
                                Text("Click the menu bar icon to open CopyPaste, or try different keys.")
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Button("Try \(suggestion.label)") { app.setShortcut(.panel, to: suggestion) }
                                    .disabled(history.recordingShortcut != nil)
                            }
                        }
                        shortcutRow(.stack)
                        shortcutRow(.pause)
                    }
                    Section("While pasting a stack") {
                        shortcutRow(.next)
                        shortcutRow(.all)
                        Text(history.copyOnlyMode ? "These shortcuts are inactive in Copy Only mode." :
                            "These shortcuts need Direct Paste. Change or turn off Paste Next to keep ⌘V available for regular paste.")
                            .foregroundStyle(.secondary)
                    }
                case .shelf:
                    Section {
                        ForEach(Shortcut.shelfCommands, id: \.self) { shortcutRow($0) }
                    }
                case .reference:
                    Section("Shelf") {
                        LabeledContent(history.copyOnlyMode ? "Copy / Copy as plain text" : "Paste / Paste as plain text", value: "↩  /  ⇧↩")
                        LabeledContent(history.copyOnlyMode ? "Quick copy" : "Quick paste", value: "⌘1 – ⌘9")
                        LabeledContent("Search / Switch focus", value: "⌘F  /  Tab")
                        LabeledContent("Add to stack and search again", value: "⌘↩")
                        if history.bindings.canFillFieldsFromShelf {
                            LabeledContent("Fill in selected template", value: "⇧⌘F")
                        }
                        LabeledContent("Switch projects", value: "⌘←  /  ⌘→")
                        LabeledContent("Return to History", value: "⇧⌘←")
                        LabeledContent("Preview / Previous or next match", value: "Space  /  ⌥↑ ⌥↓")
                        LabeledContent("Enlarge / Shrink / Reset", value: "⌘+  /  ⌘−  /  ⌘0")
                        LabeledContent("Undo / Redo", value: "⌘Z  /  ⇧⌘Z")
                    }
                    Section("Paste Special") {
                        LabeledContent("Open / Confirm / Save clip", value: "⌥↩  /  ⌘↩  /  ⌘S")
                        LabeledContent("Find / Next / Previous", value: "⌘F  /  ⌘G  /  ⇧⌘G")
                        LabeledContent("Fill in fields", value: "⇧⌘F")
                    }
                }
            }.formStyle(.grouped).id(shortcutPage)
            if shortcutPage != .reference {
                shortcutTip.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20)
            }
        }.onDisappear { app.stopRecording() }
    }

    @ViewBuilder private var shortcutTip: some View {
        if let error = history.shortcutError {
            Text(error).foregroundStyle(.orange)
        } else if let recording = history.recordingShortcut {
            Text(recording.isShelf ? "Use ⌘ and a letter. You can add modifiers. Esc cancels." :
                 "Use ⌘ or ⌃ plus another modifier and a letter or number. Esc cancels.").foregroundStyle(.secondary)
        } else if shortcutPage == .global, let warning = history.shortcutWarning {
            Text(warning).foregroundStyle(.orange)
        } else {
            Text("Click a shortcut to record new keys.").foregroundStyle(.secondary)
        }
    }
}

private struct MediaIndexSettings: View {
    @ObservedObject var history: History
    @ObservedObject var index: MediaIndex
    let app: AppController
    @State private var error: String?

    var body: some View {
        Section("Search text on this Mac") {
            Toggle("Recognize text in new images", isOn: $history.indexImages)
            Toggle("Index selectable text in new PDFs", isOn: $history.indexPDFs)
            if index.remaining > 0 {
                HStack {
                    ProgressView().controlSize(.small)
                    Text("Checking text · \(index.remaining.formatted()) left")
                    Spacer()
                    Button("Stop") { index.stop() }
                }
            } else {
                let count = history.indexedMedia.count
                HStack {
                    Text("\(count.formatted()) indexed")
                    Spacer()
                    Button("Index Older Items…") { scan() }.disabled(history.unindexedMedia.isEmpty)
                    Button("Remove Index…") { remove() }.disabled(count == 0)
                }
                if let summary = index.summary { Text(summary).foregroundStyle(.secondary) }
            }
            if let error { Text(error).foregroundStyle(.orange) }
        }
    }

    private func scan() {
        error = nil
        let ids = history.unindexedMedia
        let title = ids.count == 1 ? "Look for text in one item?" : "Look for text in \(ids.count.formatted()) items?"
        let message = "CopyPaste checks saved copies in History and projects on this Mac. It skips file paths and PDFs that do not allow copying."
        guard !ids.isEmpty, app.prompt(title, message: message, action: "Index Items") else { return }
        let eligible = Set(history.unindexedMedia)
        index.enqueue(ids.filter(eligible.contains), in: history, report: true)
    }

    private func remove() {
        error = nil
        var cancelled = false
        let removed = history.clearIndex { count in
            let title = count == 1 ? "Remove indexed text from one item?" : "Remove indexed text from \(count.formatted()) items?"
            let message = "This clears Undo and removes searchable text from saved images and PDFs. Originals, separate text clips and settings for new copies stay unchanged."
            cancelled = !app.prompt(title, message: message, action: "Remove Index", destructive: true)
            return !cancelled
        }
        if !removed && !cancelled { error = history.notice }
    }
}

import AppKit
import SwiftUI
import ServiceManagement

extension AppController {
    @objc func settings() { showSettings(.general) }

    func showSettings(_ tab: Preferences.Tab) {
        dismiss()
        if preferences == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 510),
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

    func windowWillClose(_ notification: Notification) {
        if notification.object as? NSWindow === preferences {
            stopRecording()
            DispatchQueue.main.async { [weak self] in self?.updateStack() }
        }
    }

    func chooseExcludedApp() {
        let picker = NSOpenPanel()
        picker.directoryURL = URL(fileURLWithPath: "/Applications")
        picker.allowedContentTypes = [.applicationBundle]
        picker.prompt = "Ignore App"
        guard picker.runModal() == .OK, let url = picker.url, let id = Bundle(url: url)?.bundleIdentifier,
              !history.excluded.contains(id) else { return }
        history.excluded.append(id)
    }

    func ignoreSource(_ source: Source) {
        guard !source.bundleID.isEmpty, source.bundleID != Source.local.bundleID,
              !history.excluded.contains(source.bundleID) else { return }
        let message = "Existing items will stay in your library. You can resume saving copies from this app in Settings → Privacy."
        if prompt("Ignore future copies from \(source.name)?", message: message, action: "Ignore App") {
            history.excluded.append(source.bundleID)
        }
    }
}

struct Preferences: View {
    enum Tab { case general, privacy, shortcuts }

    @ObservedObject var history: History
    let app: AppController
    @State var tab: Tab
    @State private var launch = false
    @State private var clear = false
    @State private var error: String?

    var body: some View {
        TabView(selection: $tab) {
            general.tabItem { Label("General", systemImage: "gearshape") }.tag(Tab.general)
            privacy.tabItem { Label("Privacy", systemImage: "hand.raised") }.tag(Tab.privacy)
            keyboard.tabItem { Label("Shortcuts", systemImage: "keyboard") }.tag(Tab.shortcuts)
        }
        .padding(16).frame(width: 520, height: 510)
        .onAppear {
            launch = SMAppService.mainApp.status == .enabled
        }
        .alert("Clear clipboard history?", isPresented: $clear) {
            Button("Clear History", role: .destructive) { history.prune(clear: true) }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Project items stay in their projects. This cannot be undone.") }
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
                Toggle("Paste as plain text by default", isOn: $history.plainByDefault)
            }
            Section("History") {
                Picker("Keep unpinned copies", selection: $history.retention) {
                    Text("One day").tag(1)
                    Text("One week").tag(7)
                    Text("30 days").tag(30)
                    Text("90 days").tag(90)
                    Text("One year").tag(365)
                    Text("Forever").tag(0)
                }.onChange(of: history.retention) { _, _ in history.prune() }
                HStack {
                    Text("Items saved to projects never expire.").foregroundStyle(.secondary)
                    Spacer()
                    Button("Clear History…") { clear = true }
                }
            }
            Section("Direct paste") {
                Text("Allow Accessibility access to paste into the active app with Return or a double-click. Without access, press ⌘V after selecting an item.")
                Button("Request Accessibility Access") { DirectPaste.request() }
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
                Toggle("Recognize text in new images on this Mac", isOn: $history.indexImages)
                Text("History stays in your local user account. CopyPaste ignores concealed, transient and remote copies and common password managers.")
                    .foregroundStyle(.secondary)
                if #available(macOS 15.4, *), history.board.accessBehavior == .alwaysDeny {
                    Text("Clipboard access is disabled. Allow CopyPaste in System Settings under Privacy & Security.").foregroundStyle(.orange)
                }
            }
            Section("Ignore copies from these apps") {
                ForEach(history.excluded, id: \.self) { id in
                    HStack {
                        if let icon = AppIcons.shared.icon(id) { Image(nsImage: icon).resizable().frame(width: 20, height: 20) }
                        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
                            Text(url.deletingPathExtension().lastPathComponent).help(id)
                        } else { Text(id) }
                        Spacer()
                        Button { history.excluded.removeAll { $0 == id } } label: { Image(systemName: "minus.circle") }
                            .help("Resume saving copies from \(id)")
                    }
                }
                Button("Add App…") { app.chooseExcludedApp() }
            }
        }.formStyle(.grouped)
    }

    private func shortcutRow(_ title: String, _ key: Shortcut, chord: KeyChord, standard: KeyChord) -> some View {
        LabeledContent(title) {
            if history.recordingShortcut == key {
                Text("Press keys…").foregroundStyle(Color.accentColor)
                Button("Cancel") { app.stopRecording() }
            } else {
                Button {
                    history.shortcutError = nil
                    history.recordingShortcut = key
                } label: {
                    Text(chord.label).frame(minWidth: 75)
                }
                .accessibilityLabel("Change \(title) shortcut, currently \(chord.label)")
                .help("Click to record a shortcut")
                Menu {
                    Button("Use Default  \(standard.label)") { app.setShortcut(key, to: standard) }
                    if key == .panel {
                        Button("Use \(KeyChord.alternate.label)") { app.setShortcut(key, to: .alternate) }
                    }
                } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel("Presets for \(title)")
            }
        }
    }

    private var keyboard: some View {
        Form {
            Section("Global shortcuts") {
                shortcutRow("Show CopyPaste", .panel, chord: history.bindings.panel, standard: .panel)
                shortcutRow("Start or add to stack", .stack, chord: history.bindings.stack, standard: .stack)
                if let error = history.shortcutError {
                    Text(error).foregroundStyle(.orange)
                } else if history.recordingShortcut != nil {
                    Text("Use ⌘ or ⌃ plus another modifier and a letter or number. Esc cancels.").foregroundStyle(.secondary)
                } else if let warning = history.shortcutWarning {
                    Text(warning).foregroundStyle(.orange)
                } else {
                    Text("Click a shortcut to change it.").foregroundStyle(.secondary)
                }
            }
            Section("Shelf shortcuts") {
                LabeledContent("Paste / Paste as plain text", value: "↩  /  ⇧↩")
                LabeledContent("Paste Special / Confirm", value: "⌥↩  /  ⌘↩")
                LabeledContent("Quick paste", value: "⌘1 – ⌘9")
                LabeledContent("Search / Switch focus", value: "⌘F  /  Tab")
                LabeledContent("Toggle list view", value: "⌘L")
                LabeledContent("Switch projects", value: "⌘←  /  ⌘→")
                LabeledContent("New text / New project", value: "⌘N  /  ⇧⌘N")
                LabeledContent("Preview / Edit / Rename", value: "Space  /  ⌘E  /  ⌘R")
                LabeledContent("Paste entire stack", value: KeyChord.pasteAll.label)
                LabeledContent("Pause history", value: "⌘T")
            }
        }.formStyle(.grouped).onDisappear { app.stopRecording() }
    }
}

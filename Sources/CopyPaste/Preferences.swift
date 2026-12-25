import AppKit
import SwiftUI
import ServiceManagement

extension AppController {
    @objc func settings() {
        dismiss()
        if preferences == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 510),
                                  styleMask: [.titled, .closable], backing: .buffered, defer: false)
            window.title = "CopyPaste Settings"
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: Preferences(history: history, app: self))
            window.delegate = self
            window.center()
            preferences = window
        }
        NSApp.activate()
        preferences?.makeKeyAndOrderFront(nil)
        updateStack()
    }

    func windowWillClose(_ notification: Notification) {
        if notification.object as? NSWindow === preferences {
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
}

struct Preferences: View {
    @ObservedObject var history: History
    let app: AppController
    @State private var alternate = false
    @State private var launch = false
    @State private var clear = false
    @State private var error: String?

    var body: some View {
        TabView {
            general.tabItem { Label("General", systemImage: "gearshape") }
            privacy.tabItem { Label("Privacy", systemImage: "hand.raised") }
            keyboard.tabItem { Label("Shortcuts", systemImage: "keyboard") }
        }
        .padding(16).frame(width: 520, height: 510)
        .onAppear {
            alternate = history.defaults.bool(forKey: "alternate")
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
                    } catch { self.error = error.localizedDescription }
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
                        Text(id)
                        Spacer()
                        Button { history.excluded.removeAll { $0 == id } } label: { Image(systemName: "minus.circle") }
                    }
                }
                Button("Add App…") { app.chooseExcludedApp() }
            }
        }.formStyle(.grouped)
    }

    private var keyboard: some View {
        Form {
            Section {
                Picker("Show CopyPaste", selection: Binding(get: { alternate }, set: { value in
                    if value != alternate { app.toggleShortcut(); alternate = value }
                })) {
                    Text("⇧⌘V").tag(false)
                    Text("⌥⌘V").tag(true)
                }
                if let warning = history.shortcutWarning { Text(warning).foregroundStyle(.orange) }
            }
            Section {
                LabeledContent("Paste / Paste as plain text", value: "↩  /  ⇧↩")
                LabeledContent("Paste Special / Confirm", value: "⌥↩  /  ⌘↩")
                LabeledContent("Quick paste", value: "⌘1 – ⌘9")
                LabeledContent("Search / Switch focus", value: "⌘F  /  Tab")
                LabeledContent("Toggle list view", value: "⌘L")
                LabeledContent("Switch projects", value: "⌘←  /  ⌘→")
                LabeledContent("New text / New project", value: "⌘N  /  ⇧⌘N")
                LabeledContent("Preview / Edit / Rename", value: "Space  /  ⌘E  /  ⌘R")
                LabeledContent("Start or add to stack / Paste all", value: "⇧⌘C  /  ⌃⌥⌘V")
                LabeledContent("Pause history", value: "⌘T")
            }
        }.formStyle(.grouped)
    }
}

import AppKit
import SwiftUI

@MainActor
final class DirectPasteSetupState: ObservableObject {
    enum Step: Equatable { case example, explanation, settings, ready }

    @Published private(set) var step: Step = .example
    @Published private(set) var settingsOpenFailed = false

    func show(_ step: Step, trusted: Bool) {
        settingsOpenFailed = false
        switch (step, trusted) {
        case (.example, _): self.step = .example
        case (_, true): self.step = .ready
        case (.ready, false): self.step = .settings
        default: self.step = step
        }
    }

    func didOpenSettings(_ opened: Bool) {
        settingsOpenFailed = !opened
    }

    func check(trusted: Bool) {
        if step == .settings && trusted { step = .ready }
        if step == .ready && !trusted { step = .settings }
    }
}

/// A normal CopyPaste window teaches the workflow before opening the real
/// macOS permission controls. The companion is shown only during setup.
@MainActor
final class DirectPasteSetup: NSObject, NSWindowDelegate {
    static let pendingKey = "directPasteSetupPending"
    private let state = DirectPasteSetupState()
    private let guide = AccessibilityGuide()
    private var window: NSWindow?
    private var defaults: UserDefaults?
    private var onClose: (() -> Void)?

    var isVisible: Bool { window?.isVisible == true }

    private var application: URL? {
        let url = Bundle.main.bundleURL
        return url.isFileURL && url.pathExtension.lowercased() == "app" ? url : nil
    }

    func show(_ step: DirectPasteSetupState.Step, defaults: UserDefaults, onClose: @escaping () -> Void) {
        self.defaults = defaults
        self.onClose = onClose
        guide.stop()
        state.show(step, trusted: DirectPaste.enabled)
        if window == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 375),
                                  styleMask: [.titled, .closable], backing: .buffered, defer: false)
            window.title = "CopyPaste Setup"
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            window.contentView = NSHostingView(rootView: DirectPasteSetupView(
                state: state,
                hasApplication: application != nil,
                go: { [weak self] step in
                    self?.state.show(step, trusted: DirectPaste.enabled)
                },
                openSettings: { [weak self] in self?.openSettings() },
                checkAgain: { [weak self] in self?.checkPermission() },
                close: { [weak self] in self?.window?.close() }
            ))
            self.window = window
        }
        checkPermission()
        focus()
    }

    func focus() {
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    func didBecomeActive() {
        guide.stop()
        checkPermission()
    }

    func suspend() { guide.stop() }

    func checkPermission() {
        guard window != nil else { return }
        state.check(trusted: DirectPaste.enabled)
    }

    private func openSettings() {
        let trusted = DirectPaste.enabled
        state.show(.settings, trusted: trusted)
        guard !trusted else { return }
        // Settings can quit and reopen the app to apply a permission. Resume
        // the tutorial on next launch, but only after an explicit setup action.
        defaults?.set(true, forKey: Self.pendingKey)
        let opened = guide.start(application: application) { [weak self] in
            self?.checkPermission()
            NSApp.activate()
            self?.window?.makeKeyAndOrderFront(nil)
        }
        if !opened { defaults?.removeObject(forKey: Self.pendingKey) }
        state.didOpenSettings(opened)
    }

    func windowWillClose(_ notification: Notification) {
        guide.stop()
        defaults?.removeObject(forKey: Self.pendingKey)
        defaults = nil
        window = nil
        let completion = onClose
        onClose = nil
        // Finish the old window's close before returning to the shelf.
        DispatchQueue.main.async { completion?() }
    }
}

private struct DirectPasteSetupView: View {
    @ObservedObject var state: DirectPasteSetupState
    let hasApplication: Bool
    let go: (DirectPasteSetupState.Step) -> Void
    let openSettings: () -> Void
    let checkAgain: () -> Void
    let close: () -> Void
    @State private var pastedExample = false

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Label("COPYPASTE SETUP", systemImage: "clipboard")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.accentColor)
            Group {
                switch state.step {
                case .example: example
                case .explanation: explanation
                case .settings: settings
                case .ready: ready
                }
            }
            Spacer(minLength: 0)
            HStack {
                switch state.step {
                case .example:
                    Button("Not Now", action: close).keyboardShortcut(.cancelAction)
                    Spacer()
                    primary("Continue") { go(.explanation) }
                case .explanation:
                    Button("Back") { go(.example) }
                    Spacer()
                    Button("Not Now", action: close).keyboardShortcut(.cancelAction)
                    primary("Open System Settings", action: openSettings)
                case .settings:
                    Button("Continue Without Access", action: close).keyboardShortcut(.cancelAction)
                    Spacer()
                    Button("Check Again", action: checkAgain)
                    primary("Open System Settings", action: openSettings)
                case .ready:
                    Spacer()
                    primary("Done", action: close)
                }
            }
        }
        .padding(24)
        .frame(width: 500, height: 375, alignment: .topLeading)
    }

    private var example: some View {
        Group {
            heading("Pick something you copied")
            Text("Open the shelf from the menu bar or press ⌘⇧V by default. Choose a clip to use it again.")
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label("Meet at 9:30", systemImage: "text.alignleft")
                    Spacer()
                    Button("Try This Clip") { pastedExample = true }
                }
                Divider()
                LabeledContent("Sample destination") {
                    Text(pastedExample ? "Meet at 9:30" : "Ready for the sample clip")
                        .foregroundStyle(pastedExample ? .primary : .secondary)
                        .accessibilityLabel(pastedExample ? "Sample destination contains Meet at 9:30"
                                                         : "Sample destination is empty")
                }
            }
            .padding(12)
            .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
            Text("This sample doesn’t need Accessibility and won’t touch your clipboard.")
                .foregroundStyle(.secondary)
        }
    }

    private var explanation: some View {
        Group {
            heading("Paste directly into the app you’re using")
            Text("Direct Paste uses macOS Accessibility to send ⌘V after you choose a clip. It’s optional and separate from clipboard access.")
            tip("keyboard", "Direct Paste", "Choose a clip and CopyPaste sends the paste shortcut to the active app.")
            tip("doc.on.clipboard", "Paste manually", "Without access, choose a clip and press ⌘V yourself.")
            Text("A CopyPaste guide can appear beside System Settings. You control the permission switch there.")
                .foregroundStyle(.secondary)
        }
    }

    private var settings: some View {
        Group {
            heading("Turn on CopyPaste in Accessibility")
            Text("Open System Settings → Privacy & Security → Accessibility.")
            tip("plus.circle", "Add CopyPaste if it’s missing",
                hasApplication
                    ? "Drag the CopyPaste icon from the guide into the list, or use + and choose CopyPaste.app."
                    : "Open the packaged CopyPaste.app to use the drag guide. Then add it with the + button or drag its icon from the guide.")
            tip("switch.2", "Turn on its switch", "If macOS asks, choose Quit & Reopen. Setup will resume.")
            Text(state.settingsOpenFailed
                 ? "Couldn’t open System Settings. Follow the path above, then come back and check again."
                 : "Waiting for macOS to confirm access.")
                .foregroundStyle(.secondary)
        }
    }

    private var ready: some View {
        Group {
            heading("Accessibility access is ready")
            tip("checkmark.circle.fill", "CopyPaste is allowed", "Direct Paste works when it’s selected in CopyPaste Settings → General.")
            Text("You can still use Copy Only mode or turn off access in macOS at any time.")
                .foregroundStyle(.secondary)
        }
    }

    private func heading(_ text: String) -> some View {
        Text(text).font(.title2.bold()).accessibilityAddTraits(.isHeader)
    }

    private func tip(_ symbol: String, _ title: String, _ detail: String) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).fontWeight(.semibold)
                Text(detail).foregroundStyle(.secondary)
            }
        } icon: {
            Image(systemName: symbol).foregroundStyle(Color.accentColor).accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
    }

    private func primary(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action).buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
    }
}

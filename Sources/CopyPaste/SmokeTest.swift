#if DEBUG
import AppKit

// Only the controlled receiver can get a cross-process event. Both apps use a private pasteboard.
@MainActor
final class SmokeTest {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let board = NSPasteboard.withUniqueName()
    let history: History
    private var failures = 0
    private weak var watchedDialog: NSWindow?
    private var dialogDeadline = ContinuousClock.now
    var receiverPID: pid_t?

    init() throws {
        guard let defaults = UserDefaults(suiteName: folder.lastPathComponent) else { throw AppError("Test defaults failed") }
        history = try History(store: Store(directory: folder), board: board, defaults: defaults)
    }

    private func seedSamples() {
        let project = Project(name: "Studio", color: 2)
        history.change { $0.projects = [project, Project(name: "Snippets", color: 4), Project(name: "Travel", color: 1)] }
        let samples = [
            ("TextEdit", "com.apple.TextEdit", "Meet at 9:30 by the station"),
            ("Notes", "com.apple.Notes", "Monday\n• Review sketches\n• Send proofs to the printer\n• Book studio for Thursday"),
            ("Terminal", "com.apple.Terminal", "swift build -c release"),
            ("Digital Color Meter", "com.apple.DigitalColorMeter", "#FFB25D"),
            ("Safari", "com.apple.Safari", "https://developer.apple.com/documentation/appkit"),
            ("Mail", "com.apple.mail", "The first proofs are ready. Let’s compare the paper samples in daylight before we choose the cover."),
            ("Notes", "com.apple.Notes", "Summer exhibition")
        ]
        for (i, sample) in samples.enumerated() {
            var clip = Capture.text(sample.2).clip
            clip.source = Source(name: sample.0, bundleID: sample.1)
            clip.date = Date().addingTimeInterval(Double(i - samples.count) * 180)
            history.add(Capture(clip: clip, payload: Capture.text(sample.2).payload), to: i % 2 == 0 ? project.id : nil)
        }
    }

    func check(_ condition: Bool, _ label: String) {
        print(condition ? "PASS" : "FAIL", label)
        if !condition { failures += 1 }
    }

    func key(_ panel: NSWindow, _ code: Int, text: String = "", modifiers: NSEvent.ModifierFlags = []) {
        guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
                                          timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                                          context: nil, characters: text, charactersIgnoringModifiers: text,
                                          isARepeat: false, keyCode: UInt16(code)) else { return }
        NSApp.sendEvent(event)
    }

    func click(_ panel: NSPanel, at point: NSPoint, times: Int) {
        // SwiftUI needs the pointer location again after a modal window closes.
        if let move = NSEvent.mouseEvent(with: .mouseMoved, location: point, modifierFlags: [],
                                        timestamp: ProcessInfo.processInfo.systemUptime,
                                        windowNumber: panel.windowNumber, context: nil,
                                        eventNumber: 0, clickCount: 0, pressure: 0) {
            NSApp.postEvent(move, atStart: false)
        }
        for count in 1...times {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                if let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                                                  timestamp: ProcessInfo.processInfo.systemUptime,
                                                  windowNumber: panel.windowNumber, context: nil,
                                                  eventNumber: count, clickCount: count,
                                                  pressure: type == .leftMouseDown ? 1 : 0) {
                    NSApp.postEvent(event, atStart: false)
                }
            }
        }
    }

    func snapshot(_ panel: NSWindow, _ name: String) {
        guard let view = panel.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
            check(false, "Render \(name)")
            return
        }
        view.cacheDisplay(in: view.bounds, to: rep)
        let url = URL(fileURLWithPath: ".build/\(name).png")
        guard let data = rep.representation(using: .png, properties: [:]) else {
            check(false, "Encode \(name)")
            return
        }
        do { try data.write(to: url, options: .atomic) }
        catch CocoaError.fileWriteOutOfSpace { check(false, "Save \(name) (disk full)") }
        catch { check(false, "Save \(name)") }
    }

    @discardableResult
    func inDialog(_ action: @escaping @MainActor @Sendable () -> Void) -> Timer {
        // AppKit can run the modal loop before it presents the alert.
        let timer = Timer(timeInterval: 0.4, repeats: true) { timer in
            guard MainActor.assumeIsolated({ NSApp.modalWindow?.isVisible == true }) else { return }
            timer.invalidate()
            MainActor.assumeIsolated { action() }
        }
        RunLoop.main.add(timer, forMode: .modalPanel)
        return timer
    }

    private func checkDialogTimeout() {
        guard let window = NSApp.modalWindow else { return }
        if window !== watchedDialog {
            watchedDialog = window
            dialogDeadline = .now + .seconds(15)
        } else if .now >= dialogDeadline {
            check(false, "Test dialog timed out")
            watchedDialog = nil
            NSApp.abortModal()
        }
    }

    func settle() async { try? await Task.sleep(for: .milliseconds(450)) }

    func previewText(in view: NSView) -> NSTextView? {
        if let text = view as? NSTextView, !text.isEditable { return text }
        for child in view.subviews {
            if let text = previewText(in: child) { return text }
        }
        return nil
    }

    func run(_ app: AppController) async {
        let watchdog = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkDialogTimeout() }
        }
        RunLoop.main.add(watchdog, forMode: .modalPanel)
        let group = CommandLine.arguments.dropFirst(2).first
        let core = group == nil || group == "core"
        if core || group == "settings" { await testFirstCopy(app) }
        seedSamples()
        if core || group == "keyboard" {
            testKeySafety(app)
            await testFieldCopies(app)
            await testShelfShortcuts(app)
            await testItemActions(app)
            if group == "keyboard" {
                app.showPanel()
                await settle()
                await testProjectPicker(app)
                history.filter.query = "sw"
                testFilters(app)
                app.dismiss()
            }
        }
        if core { await testShelf(app) }
        if group == nil || group == "previews" {
            await testLongMatch(app)
            await testLongLine(app)
            await testMixedFormats(app)
            await testFilePreview(app)
            await testLinkPreview(app)
            await testPDFPreview(app)
            await testSelectionPreview(app)
            await testComparison(app)
        }
        if core || group == "settings" {
            await testPrivacy(app)
            await testCleanup(app)
            await testShortcuts(app)
        }
        if core || group == "editor" {
            if group == "editor" {
                history.layout = .compact
                await testPasteSpecial(app)
            }
            await testSaveDraft(app)
            await testResumeDraft(app)
            testSavedText(app)
            await testTemplateFromSearch(app)
        }
        if core || group == "keyboard" { await testQuickSearch(app) }
        if group == "stack" { await testStack(app) }
        if core || group == "stack" {
            await testSplitStack(app)
            testCopyTiming(app)
            await testCopyOnlyMode(app)
        }
        if core || group == "projects" {
            await testProjectTransfer(app)
            await testProjectTabs(app)
        }
        if core || group == "keyboard" { await testPasteFormats(app) }
        if let group, !core, !["previews", "settings", "editor", "keyboard", "stack", "projects"].contains(group) {
            check(false, "Unknown smoke test group")
        }
        watchdog.invalidate()
        board.releaseGlobally()
        history.defaults.removePersistentDomain(forName: folder.lastPathComponent)
        try? FileManager.default.removeItem(at: folder)
        exit(failures == 0 ? 0 : 1)
    }
}
#endif

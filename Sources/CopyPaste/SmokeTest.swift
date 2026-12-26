#if DEBUG
import AppKit
import Carbon
import Quartz
import SQLite3

// Only the controlled receiver can get a cross-process event. Both apps use a private pasteboard.
@MainActor
final class SmokeTest {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let board = NSPasteboard.withUniqueName()
    let history: History
    private var failures = 0
    var receiverPID: pid_t?

    init() throws {
        guard let defaults = UserDefaults(suiteName: folder.lastPathComponent) else { throw AppError("Test defaults failed") }
        history = try History(store: Store(directory: folder), board: board, defaults: defaults)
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

    private func check(_ condition: Bool, _ label: String) {
        print(condition ? "PASS" : "FAIL", label)
        if !condition { failures += 1 }
    }

    private func key(_ panel: NSWindow, _ code: Int, text: String = "", modifiers: NSEvent.ModifierFlags = []) {
        guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
                                          timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                                          context: nil, characters: text, charactersIgnoringModifiers: text,
                                          isARepeat: false, keyCode: UInt16(code)) else { return }
        NSApp.sendEvent(event)
    }

    private func click(_ panel: NSPanel, at point: NSPoint, times: Int) {
        for count in 1...times {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                if let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                                                  timestamp: ProcessInfo.processInfo.systemUptime,
                                                  windowNumber: panel.windowNumber, context: nil,
                                                  eventNumber: count, clickCount: count, pressure: 1) {
                    NSApp.postEvent(event, atStart: false)
                }
            }
        }
    }

    private func testDrag(_ app: AppController) async {
        let panel = app.panel
        let original = history.selected
        history.move(1, extend: true)
        let ids = history.selected
        var moving: [UUID] = []
        var text: String?
        // Inspect the native writers without starting a system drag into another user's window.
        app.drag.inspect = { selection, items in
            moving = selection
            text = (items.first?.item as? NSPasteboardItem)?.string(forType: .string)
        }
        defer { app.drag.inspect = nil }
        for (index, type) in [NSEvent.EventType.leftMouseDown, .leftMouseDragged, .leftMouseDragged, .leftMouseUp].enumerated() {
            let point = NSPoint(x: 125 + 20 * index, y: 132)
            if let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                                              timestamp: ProcessInfo.processInfo.systemUptime,
                                              windowNumber: panel.windowNumber, context: nil,
                                              eventNumber: index, clickCount: 1, pressure: 1) {
                NSApp.postEvent(event, atStart: false)
            }
        }
        await settle()
        check(moving == ids && moving.count == 2 && text == ids.compactMap { history.library.clips[$0]?.text }.joined(separator: "\n"),
              "Dragging a selected card uses the whole selection in shelf order")
        check(history.selected == ids && panel.isVisible, "A drag does not collapse the selection or trigger a paste")
        if let id = original.first { history.select(id) }
    }

    private func testUndo(_ panel: NSPanel) async {
        history.show(nil)
        let version = board.changeCount
        let original = history.library
        key(panel, kVK_RightArrow, modifiers: .shift)
        let deleted = history.selected
        let payloads = deleted.map { try? history.store.payload($0) }
        key(panel, kVK_Delete)
        await settle()
        check(deleted.count == 2 && history.canUndoDelete && deleted.allSatisfy { history.library.clips[$0] == nil },
              "Delete removes both cards and offers Undo Delete")
        snapshot(panel, "undo-delete")
        key(panel, kVK_ANSI_Z, text: "z", modifiers: .command)
        check(history.library == original && history.selected == deleted &&
              deleted.map { try? history.store.payload($0) } == payloads && !history.canUndoDelete && history.canRedo,
              "Undo restores the selection, its data and the original pin order")
        key(panel, kVK_ANSI_Z, text: "z", modifiers: [.command, .shift])
        check(history.canUndoDelete && !history.canRedo && deleted.allSatisfy { history.library.clips[$0] == nil },
              "Shift Command Z repeats the deletion")
        key(panel, kVK_ANSI_Z, text: "z", modifiers: .command)
        check((try? history.store.load()) == original && board.changeCount == version,
              "Restoring from the keyboard changes only the library")
        history.show(nil)
        await settle()
    }

    private func snapshot(_ panel: NSWindow, _ name: String) {
        guard let view = panel.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
            check(false, "Render \(name)")
            return
        }
        view.cacheDisplay(in: view.bounds, to: rep)
        let url = URL(fileURLWithPath: ".build/\(name).png")
        do { try rep.representation(using: .png, properties: [:])?.write(to: url) }
        catch { check(false, "Save \(name)") }
    }

    private func settle() async { try? await Task.sleep(for: .milliseconds(450)) }

    private func previewText(in view: NSView) -> NSTextView? {
        if let text = view as? NSTextView, !text.isEditable { return text }
        for child in view.subviews {
            if let text = previewText(in: child) { return text }
        }
        return nil
    }

    private func previewScroll(in view: NSView) -> NSScrollView? {
        if let scroll = view as? NSScrollView, let window = scroll.window {
            let frame = scroll.convert(scroll.bounds, to: nil)
            if frame.midX > window.frame.width * 0.6 && frame.height > 100 { return scroll }
        }
        for child in view.subviews {
            if let scroll = previewScroll(in: child) { return scroll }
        }
        return nil
    }

    private func testImageZoom(_ panel: NSPanel, id: UUID) async {
        guard let scroll = panel.contentView.flatMap(previewScroll), let document = scroll.documentView else {
            check(false, "Scrollable image preview")
            return
        }
        let frame = scroll.convert(scroll.bounds, to: nil)
        let point = NSPoint(x: frame.midX, y: frame.midY)
        let initial = document.frame.size
        click(panel, at: point, times: 2)
        await settle()
        // Fit leaves margins along one axis. Only the other axis must double.
        let enlarged = document.frame.width > initial.width * 1.8 || document.frame.height > initial.height * 1.8
        check(enlarged && history.selected == [id] && panel.isVisible,
              "Double-click enlarges the selected image without pasting")
        snapshot(panel, "image-zoom")
        click(panel, at: point, times: 2)
        await settle()
        check(abs(document.frame.width - initial.width) < 1 && abs(document.frame.height - initial.height) < 1,
              "Double-click again fits the image")
    }

    private func quickLook(in view: NSView?) -> QLPreviewView? {
        if let quickLook = view as? QLPreviewView { return quickLook }
        for child in view?.subviews ?? [] {
            if let quickLook = quickLook(in: child) { return quickLook }
        }
        return nil
    }

    private func testPDFPreview(_ app: AppController) async {
        let panel = app.panel
        let page = NSTextView(frame: NSRect(x: 0, y: 0, width: 440, height: 290))
        page.textContainerInset = NSSize(width: 20, height: 24)
        page.backgroundColor = .white
        page.string = "Print programme\n\nThe Lighthouse exhibition opens at noon."
        page.font = .systemFont(ofSize: 18)
        page.textColor = .black
        let data = page.dataWithPDF(inside: page.bounds)
        let payload = Payload(items: [[Format(type: NSPasteboard.PasteboardType.pdf.rawValue, data: data)]])
        let pdf = Capture.describe(payload, source: .local)
        guard let id = history.add(pdf) else { check(false, "Save PDF fixture"); return }
        app.showPanel()
        defer { app.dismiss(); history.indexPDFs = false }
        await settle()
        guard let view = panel.pdfPreview,
              let word = view.document?.findString("Lighthouse", withOptions: .caseInsensitive).first else {
            check(false, "Show selectable text on a PDF page")
            return
        }
        check(history.library.clips[id]?.recognizedText == "" && !history.indexPDFs,
              "Opening a PDF does not opt into indexing")
        // PDFKit draws the page in a separate layer that the view snapshot omits.
        let visible = word.pages.contains { view.visibleRect.intersects(view.convert(word.bounds(for: $0), from: $0)) }
        check(visible, "The first paragraph is visible when opening a PDF")
        view.currentSelection = word
        panel.makeFirstResponder(view)
        await settle()
        let original = history.library
        view.copy(nil)
        let version = board.changeCount
        check(board.string(forType: .string) == "Lighthouse" &&
              board.types?.contains(.init("org.nspasteboard.TransientType")) == true,
              "PDF context menu copies the selected text through CopyPaste")
        key(panel, kVK_ANSI_C, text: "c", modifiers: .command)
        history.poll(source: .local)
        check(board.changeCount != version && board.string(forType: .string) == "Lighthouse" &&
              history.library == original && !panel.isVisible, "Command C copies only the PDF selection")
        if panel.isVisible { app.dismiss() }
        history.indexPDFs = true
        history.add(pdf)
        app.showPanel()
        history.filter.query = "Lighthouse"
        for _ in 0..<12 {
            if history.cursor == id { break }
            await settle()
        }
        await settle()
        let found = panel.contentView.flatMap(previewText)
        check(history.results.map(\.id) == [id] && found?.string.contains("Lighthouse") == true &&
              (try? history.store.payload(id)) == payload, "Find indexed PDF text and preserve the original bytes")
        snapshot(panel, "pdf-search")
    }

    private func testFilePreview(_ app: AppController) async {
        let file = folder.appendingPathComponent("Exhibition notes.txt")
        let moved = folder.appendingPathComponent("First draft.txt")
        do {
            try "Orchid Garden\nSaturday at noon".write(to: moved, atomically: true, encoding: .utf8)
            try FileManager.default.moveItem(at: moved, to: file)
        } catch { check(false, "Create a file preview fixture"); return }
        let payload = Payload(items: [file, moved].map {
            [Format(type: NSPasteboard.PasteboardType.fileURL.rawValue, data: Data($0.absoluteString.utf8))]
        })
        guard let id = history.add(Capture.describe(payload, source: .local)) else {
            check(false, "Save a file group")
            return
        }
        let panel = app.panel
        let version = board.changeCount
        app.showPanel()
        defer { app.dismiss() }
        await settle()
        snapshot(panel, "file-group")
        check(history.cursor == id && quickLook(in: panel.contentView) == nil,
              "List a file group without opening the files")
        app.showPreview(id, file: folder.appendingPathComponent("Unrelated.txt"))
        check(app.preview == nil && history.notice != nil, "Only preview a file from the selected group")
        history.notice = nil
        guard let list = panel.contentView.flatMap(previewScroll) else {
            check(false, "Scrollable file group")
            return
        }
        let frame = list.convert(list.bounds, to: nil)
        click(panel, at: NSPoint(x: frame.maxX - 21, y: frame.maxY - 25), times: 1)
        await settle()
        guard let preview = app.preview else { check(false, "Open Quick Look from a file row"); return }
        let item = quickLook(in: preview.contentView)?.previewItem as? NSURL
        check(item == file as NSURL, "Quick Look receives only the explicitly requested file")
        await settle()
        snapshot(preview, "quick-look")
        key(panel, kVK_DownArrow)
        await settle()
        history.select(id)
        await settle()
        check(quickLook(in: preview.contentView) == nil, "Returning to the file card leaves Quick Look closed")
        app.showPreview(id, file: moved)
        await settle()
        check(app.preview != nil && quickLook(in: app.preview?.contentView) == nil, "Handle a file that has moved")
        if let preview = app.preview { snapshot(preview, "moved-file") }
        key(panel, kVK_Escape)
        check(app.preview == nil && panel.isVisible && board.changeCount == version &&
              (try? history.store.payload(id)) == payload, "Preview leaves file references and clipboard unchanged")
        click(panel, at: NSPoint(x: frame.minX + 80, y: frame.minY - 18), times: 1)
        await settle()
        guard let paths = panel.contentView.flatMap(previewText) as? ClipTextView else {
            check(false, "Switch file preview to Paths")
            return
        }
        check(paths.string == [file.path, moved.path].joined(separator: "\n"), "Paths follow the file group order")
        let name = (paths.string as NSString).range(of: file.lastPathComponent)
        guard name.location != NSNotFound else { check(false, "Select a file name"); return }
        panel.makeFirstResponder(paths)
        paths.setSelectedRange(name)
        key(panel, kVK_ANSI_C, text: "c", modifiers: .command)
        history.poll(source: .local)
        check(board.string(forType: .string) == file.lastPathComponent && !panel.isVisible &&
              board.types?.contains(.init("org.nspasteboard.TransientType")) == true &&
              history.library.clips[id]?.kind == .file, "Copy one part of a path without recapturing it")
        await settle()
        check(paths.window == nil && app.search == nil, "Dismissal releases the file preview and search field")
        app.showPanel()
        await settle()
        check(app.search?.window === panel && panel.contentView.flatMap(previewScroll) != nil,
              "Reopening creates a fresh file preview")
    }

    private func testHotKey(_ app: AppController) {
        let registration = Shortcuts()
        registration.action = { if $0 == .panel { app.toggle() } }
        var event: EventRef?
        var key = EventHotKeyID(signature: 0x43505950, id: Shortcut.panel.rawValue)
        guard CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kEventHotKeyPressed), GetCurrentEventTime(),
                          0, &event) == noErr, let event else {
            check(false, "Create hotkey event")
            return
        }
        defer { ReleaseEvent(event) }
        let status = SetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                       MemoryLayout<EventHotKeyID>.size, &key)
        let handled = SendEventToEventTarget(event, GetApplicationEventTarget())
        check(status == noErr && handled == noErr && app.panel.isVisible, "Carbon shortcut event opens the shelf")
        withExtendedLifetime(registration) {}
    }

    private func testSaveDraft(_ app: AppController) async {
        app.showPanel()
        defer { app.dismiss() }
        history.move(1, extend: true)
        let original = history.library
        let version = board.changeCount
        let panel = app.panel
        key(panel, kVK_Return, text: "\r", modifiers: .option)
        await settle()
        guard let editor = panel.firstResponder as? ClipTextView else {
            check(false, "Focus the combined draft")
            return
        }
        await testDraftFind(app, editor: editor)
        editor.insertText("Save for the next edition", replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
        key(panel, kVK_ANSI_S, text: "s", modifiers: .command)
        await settle()
        check(history.draft == nil && panel.isVisible && history.results.first?.text == "Save for the next edition"
              && history.cursor == history.results.first?.id && board.changeCount == version,
              "Command S saves and selects a new clip without pasting")
        key(panel, kVK_ANSI_Z, text: "z", modifiers: .command)
        check(history.library == original, "Undo Save Clip leaves all original items unchanged")
    }

    private func testDraftFind(_ app: AppController, editor: ClipTextView) async {
        let panel = app.panel
        let version = board.changeCount
        let text = "Proofs for review\nFirst proof · 11:00\nSecond proof · 16:00"
        editor.insertText(text, replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
        key(panel, kVK_ANSI_F, text: "f", modifiers: .command)
        await settle()
        guard let finder = history.draft?.finder, finder.visible,
              let field = panel.firstResponder as? NSTextView, field.isFieldEditor else {
            check(false, "Command F focuses Find in Paste Special")
            return
        }
        field.insertText("proof", replacementRange: field.selectedRange())
        await settle()
        check(finder.query == "proof" && editor.selectedRange() == NSRange(location: 0, length: 5),
              "Find selects the first occurrence in the draft")
        key(panel, kVK_ANSI_G, text: "g", modifiers: [.command, .shift])
        check(editor.selectedRange() == (text as NSString).range(of: "proof", options: .backwards),
              "Find Previous wraps to the final occurrence")
        key(panel, kVK_ANSI_G, text: "g", modifiers: .command)
        check(editor.selectedRange().location == 0, "Find Next wraps back to the first occurrence")
        let bindings = history.bindings
        history.bindings.stack = KeyChord(key: kVK_ANSI_G, modifiers: shiftKey | cmdKey, character: "g")
        app.handleShortcut(.stack)
        history.bindings = bindings
        check(editor.selectedRange() == (text as NSString).range(of: "proof", options: .backwards) && panel.isVisible,
              "Find Previous takes priority over an older global shortcut while editing")
        finder.matchCase = true
        finder.replacement = "print"
        await settle()
        snapshot(panel, "draft-find")
        finder.replace()
        await settle()
        let once = "Proofs for review\nFirst print · 11:00\nSecond proof · 16:00"
        check(editor.string == once,
              "Replace changes only the selected case-sensitive match")
        await finder.replaceAll()
        await settle()
        check(editor.string == text.replacingOccurrences(of: "proof", with: "print") && history.draft?.text == editor.string,
              "Replace All updates the draft while the finder is open")
        let frame = panel.frame
        panel.setFrame(NSRect(x: frame.minX, y: frame.minY, width: 680, height: 320), display: true)
        await settle()
        snapshot(panel, "draft-find-narrow")
        panel.setFrame(frame, display: true)
        key(panel, kVK_Escape)
        await settle()
        check(history.draft != nil && !finder.visible && panel.firstResponder === editor, "Escape returns to the draft")
        key(panel, kVK_ANSI_Z, text: "z", modifiers: .command)
        check(editor.string == once && history.draft?.text == once, "Undo just Replace All")
        editor.undoManager?.undo()
        check(editor.string == text && history.draft?.text == text && board.changeCount == version,
              "Undo each replacement without changing the clipboard")
    }

    private func testSavedText(_ app: AppController) {
        let payload = Payload(items: [Capture.text("Original text").payload.items[0] + [
            Format(type: NSPasteboard.PasteboardType.html.rawValue, data: Data("<b>Original text</b>".utf8)),
            Format(type: "org.example.extra", data: Data([31, 32, 33]))
        ]])
        guard let id = history.add(.describe(payload, source: .local)) else { check(false, "Add text to edit"); return }
        app.showPanel()
        defer { app.dismiss() }
        history.select(id)
        func edit(_ action: @escaping @MainActor @Sendable (NSWindow, NSTextView) -> Void) {
            let timer = Timer(timeInterval: 0.35, repeats: false) { _ in
                MainActor.assumeIsolated {
                    guard let alert = NSApp.modalWindow, let view = alert.firstResponder as? NSTextView else {
                        self.check(false, "Focus the text editor")
                        NSApp.abortModal()
                        return
                    }
                    action(alert, view)
                }
            }
            let deadline = Timer(timeInterval: 2, repeats: false) { _ in
                MainActor.assumeIsolated { self.check(false, "Close the text editor"); NSApp.abortModal() }
            }
            RunLoop.main.add(timer, forMode: .modalPanel)
            RunLoop.main.add(deadline, forMode: .modalPanel)
            defer { deadline.invalidate(); timer.invalidate() }
            app.editText(id)
        }
        let before = history.library
        let version = board.changeCount
        edit { _, _ in NSApp.stopModal(withCode: .alertFirstButtonReturn) }
        check(history.library == before && (try? history.store.payload(id)) == payload && board.changeCount == version,
              "Saving unchanged text preserves HTML and all native formats")
        edit { [self] alert, view in
            view.setSelectedRange(NSRange(location: 1, length: 0))
            key(alert, kVK_ANSI_A, text: "a", modifiers: .command)
            check(view.selectedRange().length == view.string.utf16.count, "Select all inside the saved text editor")
            if view is ClipTextView {
                key(alert, kVK_ANSI_C, text: "c", modifiers: .command)
                history.poll(source: .local)
                check(board.string(forType: .string) == "Original text" &&
                      board.types?.contains(.init("org.nspasteboard.TransientType")) == true && history.library == before,
                      "Copy from the saved editor without recapturing the selection")
                key(alert, kVK_ANSI_X, text: "x", modifiers: .command)
                check(view.string.isEmpty && board.data(forType: .rtf) != nil, "Cut supplies both plain and rich text")
                key(alert, kVK_ANSI_Z, text: "z", modifiers: .command)
                check(view.string == "Original text" && history.library == before, "Undo a cut inside the editor")
            } else { check(false, "Use protected clipboard writes in the editor") }
            view.insertText("Editorial change", replacementRange: NSRange(location: 0, length: view.string.utf16.count))
            snapshot(alert, "edit-text")
            key(alert, kVK_Return, text: "\r", modifiers: .command)
        }
        check(history.library.clips[id]?.text == "Editorial change", "Command Return saves changes to the same clip")
        history.undo()
        check((try? history.store.payload(id)) == payload, "Undo an edit restores every original format")
        edit { [self] _, view in
            view.string = "Keep this draft"
            history.change { $0.delete([id]) }
            let retry = Timer(timeInterval: 0.3, repeats: false) { _ in
                MainActor.assumeIsolated {
                    let editor = NSApp.modalWindow?.firstResponder as? NSTextView
                    self.check(editor?.string == "Keep this draft" && self.history.library.clips[id] == nil,
                               "Keep unsaved text for review when the original leaves the library")
                    NSApp.stopModal(withCode: .alertSecondButtonReturn)
                }
            }
            RunLoop.main.add(retry, forMode: .modalPanel)
            NSApp.stopModal(withCode: .alertFirstButtonReturn)
        }
        check(history.library.clips[id] == nil && !history.results.contains { $0.text == "Keep this draft" },
              "Cancel does not recreate a removed clip")
    }

    private func createProject(_ app: AppController) {
        let timer = Timer(timeInterval: 0.45, repeats: false) { _ in
            MainActor.assumeIsolated {
                guard let window = NSApp.modalWindow, let editor = window.firstResponder as? NSTextView else {
                    self.check(false, "Project name field takes focus")
                    NSApp.abortModal()
                    return
                }
                editor.insertText("Design", replacementRange: editor.selectedRange())
                self.snapshot(window, "project")
                window.defaultButtonCell?.performClick(nil)
                if NSApp.modalWindow === window { NSApp.stopModal(withCode: .alertFirstButtonReturn) }
            }
        }
        RunLoop.main.add(timer, forMode: .modalPanel)
        app.editProject(pin: history.selected)
        check(history.library.projects.last?.name == "Design" && history.results.count == 1, "New project includes the selected item")
    }

    private enum PasteMode { case single, special, stack }

    private func testReceiver(_ app: AppController, mode: PasteMode) async {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: ".build/Receiver")
        let suffix = " opens at 18:00"
        let expected = mode == .stack ? ["Summer exhibition", "Meet at 9:30 by the station", "Summer exhibition"] :
            ["Summer exhibition" + (mode == .special ? suffix : "")]
        process.arguments = [board.name.rawValue] + expected
        do { try process.run() }
        catch { check(false, "Start receiver"); return }
        receiverPID = process.processIdentifier
        defer {
            if process.isRunning { process.terminate() }
            receiverPID = nil
        }
        for _ in 0..<10 {
            await settle()
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == receiverPID { break }
        }
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == receiverPID else {
            check(false, "Activate test receiver")
            return
        }
        app.showPanel()
        await settle()
        check(NSWorkspace.shared.frontmostApplication?.processIdentifier == receiverPID, "Preserve destination focus")
        if mode == .single, let other = history.results.first(where: { $0.text != "Summer exhibition" }) {
            app.paste([other.id])
            app.screenChanged()
            await settle()
            check(process.isRunning, "Screen sleep cancels a pending paste before it reaches the destination")
            app.showPanel()
            await settle()
        }
        if let sample = history.results.first(where: { $0.text == "Summer exhibition" }) { history.select(sample.id) }
        if mode == .stack {
            let ids = expected.compactMap { text in history.results.first { $0.text == text }?.id }
            app.enqueue(ids)
            await settle()
            check(history.stack.ids == ids && ids.count == 3, "Queue repeated values for the test receiver")
            for entry in history.stack.entries {
                app.pasteStack(entry.id)
                await settle()
            }
            check(history.stack.state == .closed, "The last paste closes the stack")
            app.endStack()
        } else if mode == .special {
            key(app.panel, kVK_Return, text: "\r", modifiers: .option)
            await settle()
            guard let editor = app.panel.firstResponder as? NSTextView, history.draft != nil else {
                check(false, "Activate Paste Special with a destination")
                app.dismiss()
                return
            }
            editor.insertText(suffix, replacementRange: NSRange(location: editor.string.utf16.count, length: 0))
            key(app.panel, kVK_Return, text: "\r", modifiers: .command)
        } else {
            key(app.panel, kVK_Return, text: "\r")
        }
        for _ in 0..<5 {
            await settle()
            if !process.isRunning { break }
        }
        let label = switch mode {
        case .single: "Other app receives Command-V and inserts the expected text"
        case .special: "Other app inserts the edited draft"
        case .stack: "Other app inserts three stack entries in order, including a repeat"
        }
        check(!process.isRunning && process.terminationStatus == 0, label)
    }

    private func testProjectPicker(_ app: AppController) async {
        let panel = app.panel
        let projects = history.library.projects
        history.show(nil)
        history.filter.query = "s"
        history.move(1, extend: true)
        let selection = history.selected
        await settle()
        panel.makeFirstResponder(app.search)
        key(panel, kVK_ANSI_D, text: "d", modifiers: .command)
        await settle()
        check(history.projectPicker?.mode == .pin && app.search?.currentEditor() != nil && selection.count == 2,
              "Find a pin destination while searching the shelf")
        key(panel, kVK_ANSI_S, text: "s")
        await settle()
        check(history.projectPicker?.matches(projects).map(\.name) == ["Studio", "Snippets"],
              "Match project names separately from clip text")
        snapshot(panel, "projects")
        key(panel, kVK_Escape)
        await settle()
        check(history.projectPicker == nil && history.filter.query == "s" && history.selected == selection,
              "Cancel keeps the clip search and selection")
        key(panel, kVK_ANSI_P, text: "p", modifiers: .command)
        await settle()
        key(panel, kVK_DownArrow)
        key(panel, kVK_ANSI_D, text: "d", modifiers: .command)
        tryPinWhileBusy(app, selection: selection, destination: projects[1].id)
        key(panel, kVK_Return, text: "\r")
        await settle()
        check(history.library.projects[1].members == selection && history.project == nil && history.selected == selection,
              "Pin multiple clips without changing projects")
        history.notice = nil
        key(panel, kVK_ANSI_P, text: "p", modifiers: .command)
        await settle()
        key(panel, kVK_ANSI_S, text: "s")
        key(panel, kVK_ANSI_N, text: "n")
        await settle()
        let frame = panel.frame
        panel.setFrame(NSRect(x: frame.minX, y: frame.minY, width: 680, height: 320), display: true)
        await settle()
        snapshot(panel, "projects-narrow")
        check(panel.frame.width == 680 && history.projectPicker?.destination(in: history.library.projects)?.id == projects[1].id,
              "Find and preview a saved project at narrow width")
        key(panel, kVK_Return, text: "\r")
        await settle()
        check(history.project == projects[1].id && history.results.map(\.id) == selection && panel.frame.height == 334,
              "Return opens the matching project in the original shelf layout")
        history.undo()
        check(history.library.projects == projects, "Undo the project pin as one change")
        history.show(nil)
        await settle()
    }

    private func tryPinWhileBusy(_ app: AppController, selection: [UUID], destination: UUID) {
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open(folder.appendingPathComponent("Library.sqlite").path, &db) == SQLITE_OK,
              sqlite3_exec(db, "BEGIN IMMEDIATE", nil, nil, nil) == SQLITE_OK else {
            check(false, "Hold the test library open during a project save")
            return
        }
        defer { sqlite3_exec(db, "ROLLBACK", nil, nil, nil) }
        key(app.panel, kVK_Return, text: "\r")
        let picker = history.projectPicker
        check(picker?.error != nil && picker?.selection == selection &&
              picker?.destination(in: history.library.projects)?.id == destination,
              "Keep the project and selection ready to retry after a failed pin")
    }

    private func testList(_ app: AppController) async {
        let panel = app.panel
        let agenda = """
        Summer exhibition  ·  Opening day

        09:30    Meet at the studio
        10:00    Hang the prints in the west gallery
        12:30    Lunch in the courtyard
        14:00    Walk through the show with the artists

        The doors open at 18:00. Leave two copies of the catalogue at the front desk.
        """
        var note = Capture.text(agenda).clip
        note.source = Source(name: "Notes", bundleID: "com.apple.Notes")
        history.add(Capture(clip: note, payload: Capture.text(agenda).payload))
        app.showPanel()
        key(panel, kVK_ANSI_L, text: "l", modifiers: .command)
        await settle()
        check(history.layout == .list && panel.frame.height > 334, "Switch from compact to list view")
        check(panel.contentView.flatMap(previewText)?.string == agenda, "List renders its preview immediately")
        snapshot(panel, "list")
        key(panel, kVK_ANSI_E, text: "exhibition")
        await settle()
        check(history.results.count == 2 && history.cursor == history.results.first?.id, "List search selects first match")
        snapshot(panel, "list-search")
        key(panel, kVK_DownArrow)
        check(history.cursor == history.results.last?.id && app.search?.currentEditor() != nil, "Browse results while typing")
        await settle()
        check(panel.contentView.flatMap(previewText)?.string == "Summer exhibition", "Preview follows selection")
        key(panel, kVK_UpArrow, modifiers: .shift)
        check(history.selected.count == 2, "Extend a list selection while searching")
        key(panel, kVK_ANSI_2, text: "2", modifiers: .command)
        check(!panel.isVisible && board.string(forType: .string) == "Summer exhibition", "Quick paste while typing")
        app.showPanel()
        await testResize(app)
        key(panel, kVK_ANSI_L, text: "l", modifiers: .command)
        await settle()
        check(history.layout == .compact && panel.frame.height == 224, "Toggle back to prior card size")
        app.dismiss()
    }

    private func testResize(_ app: AppController) async {
        let panel = app.panel
        let original = panel.frame
        let layout = history.activeLayout
        let height: CGFloat = layout == .compact ? 296 : (original.height > 420 ? 396 : 410)
        if layout != .compact {
            history.move(history.results.count, extend: false)
            await settle()
        }
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseDragged, .leftMouseUp] {
            let point = NSPoint(x: original.width / 2, y: (type == .leftMouseDown ? original.height : height) - 7)
            if let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                                               timestamp: ProcessInfo.processInfo.systemUptime,
                                               windowNumber: panel.windowNumber, context: nil,
                                               eventNumber: 1, clickCount: 1, pressure: 1) {
                NSApp.postEvent(event, atStart: false)
            }
        }
        await settle()
        check(panel.frame.height == height && panel.frame.minY == original.minY, "Resize \(layout.rawValue) above the dock")
        snapshot(panel, "resized-\(layout.rawValue.lowercased())")
        if layout != .compact {
            let visible = panel.contentView.map { endOfResultsVisible(in: $0, layout: layout) } == true
            check(history.cursor == history.results.last?.id && visible,
                  "Keep the last selected \(layout.rawValue) item fully visible after resize")
        }
        app.dismiss()
        app.showPanel()
        check(panel.frame.height == height, "Remember the resized \(layout.rawValue) height")
        await settle()
        click(panel, at: NSPoint(x: panel.frame.width / 2, y: panel.frame.height - 7), times: 2)
        await settle()
        check(panel.frame == original && history.defaults.double(forKey: layout.heightKey) == 0,
              "Double-click the grip to restore the default \(layout.rawValue) height")
        if layout != .list {
            for _ in 0..<3 { key(panel, kVK_ANSI_Minus, text: "-", modifiers: .command) }
            await settle()
            check(panel.frame.height == (layout == .compact ? 194 : 264), "Keep \(layout.rawValue) usable at minimum height")
            snapshot(panel, "small-\(layout.rawValue.lowercased())")
            key(panel, kVK_ANSI_0, text: "0", modifiers: .command)
        }
    }

    private func endOfResultsVisible(in view: NSView, layout: ShelfLayout) -> Bool {
        if let scroll = view as? NSScrollView, let window = scroll.window, let document = scroll.documentView {
            let frame = scroll.convert(scroll.bounds, to: nil)
            if frame.height > 100 && frame.midX <= window.frame.width / 2 {
                let area = scroll.documentVisibleRect
                return layout == .list ? area.maxY >= document.bounds.maxY - 1 : area.maxX >= document.bounds.maxX - 1
            }
        }
        return view.subviews.contains { endOfResultsVisible(in: $0, layout: layout) }
    }

    private func testPasteSpecial(_ app: AppController) async {
        let panel = app.panel
        history.add(.text("Friday, 18:00–21:00\nWest Gallery, 14 Linden Street\nEntrance from the courtyard"))
        history.add(.text("Join us for the opening of our new print show. The artists will give a short tour at 19:00."))
        history.add(.text("Summer exhibition  ·  Private view"))
        let original = history.library
        let version = board.changeCount
        app.showPanel()
        history.move(2, extend: true)
        let ids = history.selected
        key(panel, kVK_Return, text: "\r", modifiers: .option)
        await settle()
        guard let draft = history.draft, let editor = panel.firstResponder as? NSTextView, editor.isEditable else {
            check(false, "Paste Special focuses the editor")
            app.dismiss()
            return
        }
        check(draft.ids == ids && ids.count == 3, "Paste Special uses selection order")
        draft.join(with: .paragraph)
        await settle()
        check(editor.string == ids.compactMap { original.clips[$0]?.text }.joined(separator: "\n\n"),
              "Changing separator updates the editor")
        snapshot(panel, "paste-special")
        editor.insertText("One-time edit", replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
        check(draft.text == "One-time edit", "Editor changes the draft")
        key(panel, kVK_ANSI_Z, text: "z", modifiers: .command)
        check(draft.text == ids.compactMap { original.clips[$0]?.text }.joined(separator: "\n\n"),
              "Undo stays inside the draft")
        key(panel, kVK_ANSI_Z, text: "z", modifiers: [.command, .shift])
        check(draft.text == "One-time edit", "Redo restores the draft edit")
        draft.text = TextTransform.upper.apply(to: draft.text)
        await settle()
        check(editor.string == "ONE-TIME EDIT", "A transform updates the text view")
        key(panel, kVK_ANSI_Z, text: "z", modifiers: .command)
        check(draft.text == "One-time edit", "Undo a transform without losing previous edits")
        draft.resetEdits()
        await settle()
        key(panel, kVK_ANSI_Z, text: "z", modifiers: .command)
        check(draft.text == "One-time edit", "Undo Reset Edits")
        key(panel, kVK_Escape)
        await settle()
        check(history.draft == nil && panel.isVisible && history.selected == ids && panel.frame.height == 224,
              "Escape returns to the prior selection and card size")
        check(version == board.changeCount && history.library == original, "Cancel leaves clipboard and library intact")
        key(panel, kVK_Return, text: "\r", modifiers: .option)
        await settle()
        guard let second = panel.firstResponder as? ClipTextView, second.isEditable else {
            check(false, "Return to the editor")
            app.dismiss()
            return
        }
        let initial = second.string
        let prefix = String(initial.prefix(6))
        second.setSelectedRange(NSRange(location: 0, length: prefix.utf16.count))
        key(panel, kVK_ANSI_C, text: "c", modifiers: .command)
        check(panel.isVisible && board.string(forType: .string) == prefix && second.string == initial,
              "Copy a selection without closing the editor")
        key(panel, kVK_ANSI_X, text: "x", modifiers: .command)
        history.poll(source: .local)
        check(second.string == String(initial.dropFirst(6)) && board.string(forType: .string) == prefix &&
              board.types?.contains(.init("org.nspasteboard.TransientType")) == true && history.library == original,
              "Cut a selection without capturing it in history")
        key(panel, kVK_ANSI_Z, text: "z", modifiers: .command)
        check(second.string == initial, "Undo a cut")
        history.draft?.reverse()
        history.draft?.join(with: .custom, custom: " • ")
        app.submitDraft(copyOnly: true)
        let expected = ids.reversed().compactMap { original.clips[$0]?.text }.joined(separator: " • ")
        check(!panel.isVisible && history.draft == nil && board.string(forType: .string) == expected &&
              history.library == original, "Copy a combined draft without reordering history")
    }

    private func testShortcuts(_ app: AppController) async {
        app.showSettings(.shortcuts)
        await settle()
        guard let window = app.preferences else { check(false, "Open shortcut settings"); return }
        defer { window.close() }
        snapshot(window, "shortcuts")
        let before = history.bindings
        history.recordingShortcut = .panel
        key(window, kVK_ANSI_C, text: "c", modifiers: [.command, .shift])
        check(history.shortcutError != nil && history.bindings == before, "Reject a duplicate global shortcut")
        key(window, kVK_Escape)
        check(history.recordingShortcut == nil && history.bindings == before, "Cancel recording with Escape")
        history.recordingShortcut = .panel
        let modifiers: NSEvent.ModifierFlags = [.control, .option, .shift, .command]
        key(window, kVK_ANSI_K, text: "k", modifiers: modifiers)
        let saved = KeyBindings.load(from: history.defaults)
        check(saved.panel.key == kVK_ANSI_K && history.recordingShortcut == nil, "Record and persist a new global shortcut")
        let otherApp = Shortcuts()
        let taken = KeyChord(key: kVK_ANSI_J, modifiers: cmdKey | shiftKey | controlKey | optionKey, character: "J")
        _ = otherApp.register(.stack, taken)
        app.setShortcut(.panel, to: taken)
        check(history.shortcutError != nil && history.bindings == saved && !otherApp.register(.panel, saved.panel),
              "An unavailable replacement keeps the old registration and preference")
        history.recordingShortcut = .panel
        key(window, kVK_ANSI_K, text: "k", modifiers: [.control, .shift, .command])
        check(history.bindings.panel.modifiers == cmdKey | shiftKey | controlKey && otherApp.register(.panel, saved.panel),
              "A valid replacement releases the previous chord")
        app.setShortcut(.all, to: taken)
        check(history.shortcutError != nil && history.bindings.active(.all) == .pasteAll,
              "Reject unavailable stack shortcuts before starting a stack")
        history.recordingShortcut = .next
        key(window, kVK_ANSI_U, text: "u", modifiers: modifiers)
        let next = history.bindings.next
        check(next.key == kVK_ANSI_U && otherApp.register(.next, next),
              "A custom Paste Next stays available to other apps while in Settings")
        app.setShortcut(.next, to: nil)
        check(KeyBindings.load(from: history.defaults).active(.next) == nil, "Turn off Paste Next and keep its last shortcut")
        history.recordingShortcut = .pause
        key(window, kVK_ANSI_V, text: "v", modifiers: .command)
        check(history.shortcutError != nil && history.bindings.active(.pause) == nil, "Keep ordinary paste out of global shortcuts")
        history.recordingShortcut = .next
        key(window, kVK_ANSI_V, text: "v", modifiers: .command)
        check(history.bindings.active(.next) == .pasteNext && history.recordingShortcut == nil, "Restore ⌘V only for Paste Next")
        app.setShortcut(.panel, to: nil)
        check(otherApp.register(.pause, history.bindings.panel), "Turning off a global shortcut releases it immediately")
    }

    private func testPrivacy(_ app: AppController) async {
        guard let choices = app.statusMenu().item(withTitle: "Pause For")?.submenu,
              let item = choices.item(withTag: PauseDuration.fifteenMinutes.rawValue) else {
            check(false, "Menu bar offers pause durations")
            return
        }
        choices.performActionForItem(at: choices.index(of: item))
        check(history.paused && history.resumeAt != nil && app.statusMenu().item(withTitle: "Resume History") != nil,
              "Timed pause from the menu bar")
        app.showPanel()
        await settle()
        snapshot(app.panel, "paused")
        let frame = app.panel.frame
        app.panel.setContentSize(NSSize(width: 610, height: frame.height))
        await settle()
        snapshot(app.panel, "paused-narrow")
        app.panel.setFrame(frame, display: true)
        let count = history.library.clips.count
        let timer = Timer(timeInterval: 0.4, repeats: false) { _ in
            MainActor.assumeIsolated {
                NSApp.stopModal(withCode: .alertFirstButtonReturn)
            }
        }
        RunLoop.main.add(timer, forMode: .modalPanel)
        app.ignoreSource(Source(name: "Notes", bundleID: "com.apple.Notes"))
        check(history.excluded == ["com.apple.Notes"] && history.library.clips.count == count,
              "Ignoring an app keeps its existing clips")
        app.showSettings(.privacy)
        await settle()
        if let window = app.preferences { snapshot(window, "privacy"); window.close() }
        history.paused = false
    }

    private func testCleanup(_ app: AppController) async {
        app.showSettings(.general)
        await settle()
        if let window = app.preferences { snapshot(window, "general") }
        app.showSettings(.history)
        await settle()
        guard let window = app.preferences else { check(false, "Open history settings"); return }
        defer { window.close() }
        snapshot(window, "history-settings")
        let project = Project(name: "Saved for later", color: 2)
        history.change { $0.projects.append(project) }
        guard let kept = history.add(.text("Keep this note"), to: project.id),
              let deleted = history.add(.text("Temporary note")) else { return }
        let before = history.library
        let version = board.changeCount
        let request = HistoryCleanup.clear(CleanupFilter(source: .local, kind: .text))
        func review(_ answer: NSApplication.ModalResponse) -> Bool {
            history.clean(request) { review in
                let timer = Timer(timeInterval: 0.4, repeats: false) { _ in
                    MainActor.assumeIsolated {
                        if let dialog = NSApp.modalWindow { self.snapshot(dialog, "history-review") }
                        NSApp.stopModal(withCode: answer)
                    }
                }
                RunLoop.main.add(timer, forMode: .modalPanel)
                return app.confirmCleanup(request, review: review)
            }
        }
        check(!review(.alertSecondButtonReturn) && history.library == before && window.isVisible,
              "Cancel history cleanup without losing any saved items")
        check(review(.alertFirstButtonReturn) && history.library.clips[kept]?.inHistory == false &&
              history.library.clips[deleted] == nil && history.library.projects == before.projects,
              "Confirmed app and type cleanup preserves project items")
        check(!history.canUndo && !history.canRedo && board.changeCount == version &&
              (try? history.store.load()) == history.library, "Clear persists without changing the clipboard")
        await settle()
        snapshot(window, "history-cleaned")
    }

    private func isVisible(_ range: NSRange, in view: NSTextView) -> Bool {
        guard let layout = view.layoutManager, let container = view.textContainer else { return false }
        let glyphs = layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        let bounds = layout.boundingRect(forGlyphRange: glyphs, in: container)
            .offsetBy(dx: view.textContainerOrigin.x, dy: view.textContainerOrigin.y)
        return view.visibleRect.intersects(bounds)
    }

    private func testLongMatch(_ app: AppController) async {
        let panel = app.panel
        let line = "Before the match, compare the first proof with the final exhibition layout.\n"
        let text = String(repeating: line, count: 120) + "Find the quiet café in the park.\n" +
            String(repeating: "After the match.\n", count: 80) + "Meet at the quiet café tomorrow."
        history.add(.text(text))
        history.layout = .list
        app.showPanel()
        history.filter.query = "\"quiet cafe\""
        await settle()
        guard let view = panel.contentView.flatMap(previewText) as? ClipTextView, let layout = view.layoutManager else {
            check(false, "Text preview available")
            app.dismiss()
            return
        }
        let range = (view.string as NSString).range(of: "quiet café")
        guard range.location != NSNotFound else { check(false, "Matched text in preview"); app.dismiss(); return }
        check(isVisible(range, in: view), "Scroll the preview to a distant match")
        check(layout.temporaryAttribute(.backgroundColor, atCharacterIndex: range.location, effectiveRange: nil) != nil,
              "Highlight the matched phrase")
        let last = (view.string as NSString).range(of: "quiet café", options: .backwards)
        check(last != range && layout.temporaryAttribute(.backgroundColor, atCharacterIndex: last.location, effectiveRange: nil) != nil,
              "Highlight later occurrences of a phrase")
        snapshot(panel, "long-match")
        let original = panel.frame
        panel.setFrame(NSRect(x: original.minX, y: original.minY, width: 850, height: 320), display: true)
        await settle()
        check(isVisible(range, in: view), "Keep a highlighted passage visible after text wraps at a new width")
        panel.setFrame(original, display: true)
        await settle()
        panel.makeFirstResponder(app.search)
        key(panel, kVK_DownArrow, modifiers: .option)
        await settle()
        check(isVisible(last, in: view) && app.search?.currentEditor() != nil && history.cursor == history.results.first?.id,
              "Move to the next match without leaving search or changing clips")
        key(panel, kVK_DownArrow, modifiers: .option)
        await settle()
        check(isVisible(range, in: view), "Wrap from the final match to the first")
        key(panel, kVK_UpArrow, modifiers: .option)
        await settle()
        check(isVisible(last, in: view), "Step back to the last match")
        panel.makeFirstResponder(view)
        view.setSelectedRange(range)
        let prior = history.library
        view.copy(nil)
        history.poll(source: .local)
        check(board.string(forType: .string) == "quiet café" && prior == history.library &&
              board.types?.contains(.init("org.nspasteboard.TransientType")) == true,
              "Context menu copy keeps preview selections out of history")
        let version = board.changeCount
        key(panel, kVK_ANSI_C, text: "c", modifiers: .command)
        check(board.changeCount != version && board.string(forType: .string) == "quiet café" && prior == history.library,
              "Copy only the selected preview text")
        app.dismiss()
        app.showPanel()
        let frame = panel.frame
        var matchesVisible = true
        for width in [680, 850, 680, 980] {
            panel.setFrame(NSRect(x: frame.minX, y: frame.minY, width: CGFloat(width), height: 360), display: true)
            history.filter.query = "exhibition"
            try? await Task.sleep(for: .milliseconds(130))
            history.filter.query = "\"quiet cafe\""
            panel.setFrame(frame, display: true)
            try? await Task.sleep(for: .milliseconds(220))
            guard let current = panel.contentView.flatMap(previewText), current.string == text,
                  isVisible(range, in: current) else { matchesVisible = false; break }
        }
        check(matchesVisible, "Reveal the distant match after repeated resizes and query changes")
        app.dismiss()
    }

    private func testMixedFormats(_ app: AppController) async {
        let panel = app.panel
        app.showPanel()
        defer { app.dismiss() }
        if let color = history.results.first(where: { $0.kind == .color }) {
            history.select(color.id)
            await settle()
            snapshot(panel, "color")
        }
        let title = NSAttributedString(string: "Proofs for review", attributes: [.font: NSFont.boldSystemFont(ofSize: 23)])
        guard let data = title.rtf(from: NSRange(location: 0, length: title.length), documentAttributes: [:]) else {
            check(false, "Generate rich text")
            return
        }
        let rich = Payload(items: [[Format(type: NSPasteboard.PasteboardType.rtf.rawValue, data: data)]])
        guard let note = history.add(Capture.describe(rich, source: .local)) else { check(false, "Add rich text"); return }
        history.select(note)
        await settle()
        guard let preview = panel.contentView.flatMap(previewText), !preview.string.isEmpty else {
            check(false, "Show a rich text preview")
            return
        }
        let font = preview.textStorage?.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
        check(preview.string == title.string && font?.pointSize == 23 && preview.usesAdaptiveColorMappingForDarkAppearance,
              "Preserve the rich text font and adapt colors for dark mode")
        snapshot(panel, "rich")

        let paths = ["/tmp/Prints/First proof.pdf", "/tmp/Prints/Åland.pdf"]
        let files = Payload(items: paths.map { path in
            [Format(type: NSPasteboard.PasteboardType.fileURL.rawValue, data: Data(URL(fileURLWithPath: path).absoluteString.utf8))]
        })
        let image = NSImage(size: NSSize(width: 640, height: 110))
        image.lockFocus()
        NSColor.white.setFill()
        NSRect(origin: .zero, size: image.size).fill()
        NSString(string: "Orchid Garden").draw(at: NSPoint(x: 32, y: 20),
            withAttributes: [.foregroundColor: NSColor.black, .font: NSFont.systemFont(ofSize: 52)])
        image.unlockFocus()
        guard let bytes = image.tiffRepresentation, let group = history.add(Capture.describe(files, source: .local)) else {
            check(false, "Generate mixed formats")
            return
        }
        let picture = Payload(items: [[Format(type: NSPasteboard.PasteboardType.tiff.rawValue, data: bytes)]])
        guard let id = history.add(Capture.describe(picture, source: .local)) else { check(false, "Add image"); return }
        history.filter.query = "orchid"
        for _ in 0..<24 {
            if history.cursor == id { break }
            await settle()
        }
        await settle()
        guard let recognized = history.library.clips[id]?.recognizedText, history.cursor == id else {
            check(false, "Find image by recognized text")
            return
        }
        check(recognized.localizedStandardContains("orchid") &&
              history.library.clips[id].flatMap(history.cachedThumbnail(for:)) != nil,
              "List finds the indexed image and shows its thumbnail")
        snapshot(panel, "image-search")
        if let text = panel.contentView.flatMap(previewText) as? ClipTextView, text.string == recognized {
            let range = (recognized as NSString).range(of: "Garden", options: .caseInsensitive)
            let hit = (recognized as NSString).range(of: "Orchid", options: .caseInsensitive)
            check(hit.location != NSNotFound && text.layoutManager?.temporaryAttribute(
                .backgroundColor, atCharacterIndex: hit.location, effectiveRange: nil) != nil,
                "Highlight the search hit in recognized image text")
            panel.makeFirstResponder(text)
            key(panel, kVK_ANSI_A, text: "a", modifiers: .command)
            check(text.selectedRange() == NSRange(location: 0, length: recognized.utf16.count) &&
                  history.selected == [id], "Select all inside a focused image transcript")
            if range.location != NSNotFound {
                text.setSelectedRange(range)
                let saved = history.library
                text.copy(nil)
                history.poll(source: .local)
                check(board.string(forType: .string)?.lowercased() == "garden" && saved == history.library &&
                      board.types?.contains(.init("org.nspasteboard.TransientType")) == true,
                      "Copy one recognized word without adding a card or changing the image")
            } else { check(false, "Select a word in the image text") }
            panel.makeFirstResponder(nil)
        } else { check(false, "Search opens selectable text in an image preview") }
        history.filter = Filter()
        history.select(id)
        await settle()
        check(panel.contentView.flatMap(previewText) == nil, "Leave the OCR search to inspect the image")
        snapshot(panel, "image-preview")
        await testImageZoom(panel, id: id)
        history.indexImages = false
        app.rotate(id, .right)
        await settle()
        let turned = try? history.store.payload(id).imageData?.properties
        check(turned?[kCGImagePropertyPixelHeight] as? Int == bytes.properties?[kCGImagePropertyPixelWidth] as? Int &&
              history.library.clips[id]?.recognizedText == "" && history.cursor == id,
              "Rotate a loaded image and clear the old transcript")
        snapshot(panel, "image-rotated")
        key(panel, kVK_ANSI_Z, text: "z", modifiers: .command)
        await settle()
        check((try? history.store.payload(id)) == picture && history.library.clips[id]?.recognizedText == recognized,
              "Undo rotation restores the original file and recognized text")
        history.indexImages = true
        history.select(group, toggle: true)
        history.select(note, toggle: true)
        let before = history.library
        key(panel, kVK_Return, text: "\r", modifiers: .option)
        await settle()
        let expected = ([recognized] + paths + [title.string]).joined(separator: "\n")
        check(history.draft?.text == expected, "Combine recognized text, file paths and rich text in order")
        app.submitDraft(copyOnly: true)
        check(board.string(forType: .string) == expected && history.library == before && board.data(forType: .rtf) == nil,
              "Copy the mixed draft as plain text and leave the originals intact")
    }

    private func testNarrowShelf(_ app: AppController) async {
        let panel = app.panel
        let previous = panel.appearance
        defer { app.dismiss(); panel.appearance = previous }
        panel.appearance = NSAppearance(named: .aqua)
        history.layout = .list
        app.showPanel()
        await settle()
        let original = panel.frame
        panel.setFrame(NSRect(x: original.minX, y: original.minY, width: 850, height: 410), display: true)
        if let clip = history.results.first(where: { $0.kind == .link }) { history.select(clip.id) }
        await settle()
        snapshot(panel, "list-light")
        check(panel.contentView.flatMap(previewText) != nil, "A narrow list still shows the link preview")
        panel.setFrame(NSRect(x: original.minX, y: original.minY, width: 680, height: 380), display: true)
        await settle()
        snapshot(panel, "list-narrow")
        check(panel.contentView.flatMap(previewText) == nil, "Small windows make room for the results")
        history.move(-1, extend: true)
        key(panel, kVK_Return, text: "\r", modifiers: .option)
        history.draft?.join(with: .custom, custom: " • ")
        await settle()
        panel.setFrame(NSRect(x: original.minX, y: original.minY, width: 680, height: 380), display: true)
        await settle()
        snapshot(panel, "editor-narrow")
        check(panel.frame.width == 680 && panel.firstResponder is NSTextView, "Edit a combined draft in a narrow window")
    }

    private func testFilters(_ app: AppController) {
        let query = history.filter.query
        let before = board.changeCount
        func choose(_ title: String, in section: String? = nil) {
            let menu = app.filterMenu()
            let options = section.flatMap { menu.item(withTitle: $0)?.submenu } ?? menu
            guard let item = options.item(withTitle: title) else { check(false, "Find filter \(title)"); return }
            options.performActionForItem(at: options.index(of: item))
        }
        choose("Terminal", in: "Application")
        choose("Last 7 days", in: "Copied")
        choose("Text", in: "Type")
        choose("Pinned Only")
        check(history.filter.source?.bundleID == "com.apple.Terminal" && history.filter.days == 7 &&
              history.filter.kind == .text && history.filter.pinnedOnly && history.results.count == 1,
              "Use app, date, type and pinned filters together with the search text")
        choose("Terminal", in: "Application")
        check(history.filter.source == nil && history.filter.days == 7 && history.filter.query == query,
              "Choosing a checked filter removes only that filter")
        choose("Clear Filters")
        check(history.filter == Filter(query: query) && history.results.count == 1 && board.changeCount == before,
              "Clear Filters keeps the search and clipboard")
    }

    private func testItemActions(_ app: AppController) async {
        guard #available(macOS 14.4, *) else { return }
        app.showPanel()
        defer { app.dismiss() }
        let before = history.library
        guard let color = history.results.first(where: { $0.kind == .color }) else {
            check(false, "Select a color for item actions")
            return
        }
        history.select(color.id)
        history.move(-1, extend: false)
        history.move(1, extend: true)
        let group = app.itemActionsMenu()
        check(history.cursor == color.id && history.selection.count == 2 && group?.item(withTitle: "Projects") != nil &&
              group?.item(withTitle: "Copy as RGB") == nil, "Offer only group actions for a range")
        history.select(color.id)
        guard let menu = app.itemActionsMenu(), let index = menu.items.firstIndex(where: { $0.title == "Copy as RGB" }) else {
            check(false, "Offer the selected color in RGB")
            return
        }
        menu.performActionForItem(at: index)
        await settle()
        check(!app.panel.isVisible && board.string(forType: .string) == "rgb(255, 178, 93)" && history.library == before,
              "Use a color action without changing history")
    }

    private func testShelfShortcuts(_ app: AppController) async {
        let panel = app.panel
        let saved = history.bindings
        let layout = history.layout
        defer {
            app.preferences?.close()
            app.dismiss()
            history.bindings = saved
            history.layout = layout
        }
        app.showSettings(.shortcuts)
        await settle()
        guard let window = app.preferences else { check(false, "Open shortcut settings"); return }
        history.recordingShortcut = .toggleList
        key(window, kVK_ANSI_C, text: "c", modifiers: .command)
        check(history.shortcutError != nil && history.bindings == saved, "Keep Copy available when recording shelf keys")
        key(window, kVK_ANSI_K, text: "k", modifiers: [.control, .option, .command])
        let custom = history.bindings[.toggleList]
        check(custom.key == kVK_ANSI_K && KeyBindings.load(from: history.defaults).active(.toggleList) == custom,
              "Save the replacement shelf shortcut")
        let otherApp = Shortcuts()
        check(otherApp.register(.next, custom), "Shelf keys stay available to other applications")
        otherApp.remove(.next)
        window.close()
        history.layout = .cards
        app.showPanel()
        await settle()
        key(panel, kVK_ANSI_L, text: "l", modifiers: .command)
        check(history.layout == .cards, "The old list shortcut stops working immediately")
        key(panel, kVK_ANSI_K, text: "k", modifiers: [.control, .option, .command])
        check(history.layout == .list, "A custom shelf shortcut switches layouts")
        let pin = KeyChord(key: kVK_ANSI_J, modifiers: cmdKey, character: "J")
        app.setShortcut(.pin, to: pin)
        key(panel, kVK_ANSI_J, text: "j", modifiers: .command)
        check(history.projectPicker?.mode == .pin, "Open the project picker with a custom pin shortcut")
        key(panel, kVK_ANSI_P, text: "p", modifiers: .command)
        key(panel, kVK_ANSI_J, text: "j", modifiers: .command)
        check(history.projectPicker?.mode == .pin, "Use the same shortcut to change the picker mode")
        app.closeProjects()
        app.setShortcut(.pin, to: nil)
        key(panel, kVK_ANSI_J, text: "j", modifiers: .command)
        check(history.projectPicker == nil, "Disabling a shelf shortcut releases its key")
        app.showPasteSpecial(history.selected)
        key(panel, kVK_ANSI_K, text: "k", modifiers: [.control, .option, .command])
        check(history.draft != nil && history.layout == .list, "Keep shelf shortcuts out of Paste Special")
    }

    private func testKeySafety(_ app: AppController) {
        app.showPanel()
        defer { app.dismiss() }
        let panel = app.panel
        let original = history.library
        let version = board.changeCount
        func press(_ code: Int, _ text: String = "", _ flags: NSEvent.ModifierFlags = [],
                   repeating: Bool = false, inWindow: Bool = true) {
            guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                                              timestamp: ProcessInfo.processInfo.systemUptime,
                                              windowNumber: inWindow ? panel.windowNumber : 0, context: nil,
                                              characters: text, charactersIgnoringModifiers: text,
                                              isARepeat: repeating, keyCode: UInt16(code)) else {
                check(false, "Create key event")
                return
            }
            _ = app.keyDown(event)
        }
        press(kVK_RightArrow, repeating: true)
        check(history.cursor == history.results[1].id, "Holding an arrow still navigates")
        let deleteCases: [(String, Int, NSEvent.ModifierFlags, Bool, Bool)] = [
            ("repeated", kVK_Delete, [], true, true),
            ("Control", kVK_ForwardDelete, .control, false, true),
            ("Option", kVK_Delete, .option, false, true),
            ("windowless", kVK_Delete, [], false, false)
        ]
        for (label, code, flags, repeating, window) in deleteCases {
            press(code, "", flags, repeating: repeating, inWindow: window)
            check(history.library == original, "Ignore \(label) Delete")
            if history.library != original { history.undo() }
        }
        press(kVK_ANSI_T, "t", [.command, .option])
        check(!history.paused, "Additional modifiers do not pause history")
        history.paused = false
        press(kVK_ANSI_T, "t", .command)
        press(kVK_ANSI_T, "t", .command, repeating: true)
        check(history.paused, "Holding Command T toggles pause just once")
        history.paused = false
        press(kVK_Return, "\r", .control)
        check(panel.isVisible && board.changeCount == version, "Control Return does not paste")
        if !panel.isVisible { app.showPanel() }
        app.showPasteSpecial(history.selected)
        let draft = history.draft
        draft?.text = "Temporary example"
        press(kVK_ANSI_S, "s", [.command, .option])
        check(draft != nil && history.draft === draft && history.library == original,
              "An extra modifier cannot save a draft")
        press(kVK_ANSI_F, "f", .command)
        press(kVK_ANSI_F, "f", .command, repeating: true)
        check(draft?.finder.visible == true, "Holding Command F keeps the draft finder open")
        press(kVK_Return, "\r", .command, repeating: true)
        check(history.draft === draft && panel.isVisible && board.changeCount == version,
              "Repeated Command Return does not submit the draft")
    }

    private func testQuickSearch(_ app: AppController) async {
        let panel = app.panel
        let passage = String(repeating: "Garden notes. ", count: 160_000)
        history.add(.text(passage))
        history.add(.text("Magnolia by the gate"))
        history.add(.text("Magnolia in bloom"))
        history.add(.text("Newest item"))
        history.layout = .cards
        app.showPanel()
        defer { app.dismiss() }
        await settle()
        func search(_ text: String) {
            panel.makeFirstResponder(app.search)
            guard let editor = app.search?.currentEditor() as? NSTextView else {
                check(false, "Focus live search")
                return
            }
            editor.insertText(text, replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
        }
        let version = board.changeCount
        search("garden")
        search("magnolia")
        check(history.isSearching && history.selected.isEmpty && board.changeCount == version,
              "Changing a long search clears the previous selection")
        key(panel, kVK_ANSI_2, text: "2", modifiers: .command)
        check(!panel.isVisible && board.string(forType: .string) == "Magnolia by the gate",
              "Immediate quick paste uses the latest search")
        check(history.filter == Filter() && !history.isSearching, "A dismissed shelf stops searching new copies")
        app.showPanel()
        await settle()
        search("bloom")
        key(panel, kVK_Return, text: "\r")
        check(!panel.isVisible && board.string(forType: .string) == "Magnolia in bloom",
              "Immediate Return uses the latest search")
        app.showPanel()
        await settle()
        search("garden")
        key(panel, kVK_Escape)
        await settle()
        check(panel.isVisible && !history.isSearching && history.filter == Filter() &&
              history.results.first?.text == "Magnolia in bloom", "Escape prevents stale results after clearing search")
    }

    private func testShelf(_ app: AppController) async {
        let panel = app.panel
        testHotKey(app)
        if !panel.isVisible { app.showPanel() }
        await settle()
        print("Shelf frame", panel.frame, "key", panel.isKeyWindow)
        check(panel.isVisible && panel.isKeyWindow, "Panel takes key focus")
        check(panel.frame.height == 334, "Regular layout")
        snapshot(panel, "shelf")
        await testResize(app)
        key(panel, kVK_ANSI_Equal, text: "=", modifiers: .command)
        check(panel.frame.height == 374, "Enlarge cards from the keyboard")
        key(panel, kVK_ANSI_L, text: "l", modifiers: .command)
        await settle()
        check(history.defaults.double(forKey: "listHeight") == 0 && panel.frame.height != 374, "List has its own saved height")
        key(panel, kVK_ANSI_L, text: "l", modifiers: .command)
        await settle()
        check(panel.frame.height == 374, "Return to a resized card layout")
        key(panel, kVK_ANSI_0, text: "0", modifiers: .command)
        check(panel.frame.height == 334, "Reset card size from the keyboard")
        await testDrag(app)
        await testUndo(panel)
        await testProjectPicker(app)
        key(panel, kVK_RightArrow)
        check(history.cursor == history.results[1].id, "Right arrow selects the next item")
        let selectedClip = history.results[1]
        key(panel, kVK_Return, text: "\r")
        check(!panel.isVisible && board.string(forType: .string) == selectedClip.text, "Return outputs selection")
        app.showPanel()
        check(history.cursor == selectedClip.id && history.results.first?.id == selectedClip.id, "Reopen on pasted item")
        await settle()
        key(panel, kVK_ANSI_S, text: "s")
        key(panel, kVK_ANSI_W, text: "w")
        await settle()
        check(history.filter.query == "sw" && history.results.count == 1, "Type to search")
        testFilters(app)
        key(panel, kVK_Escape)
        await settle()
        print("After Escape: visible", panel.isVisible, "key", panel.isKeyWindow, "results", history.results.count,
              "search length", history.filter.query.count)
        check(panel.isVisible && history.results.count == 7, "Escape clears search first")
        if !panel.isVisible || history.results.count != 7 { app.showPanel(); await settle() }
        key(panel, kVK_RightArrow, modifiers: .command)
        await settle()
        check(history.results.count == 4, "Switch projects")
        key(panel, kVK_LeftArrow, modifiers: .command)
        await settle()
        click(panel, at: NSPoint(x: 350, y: 132), times: 1)
        await settle()
        check(history.cursor == history.results[1].id, "Click selects second card")
        let clicked = history.results[2]
        click(panel, at: NSPoint(x: 615, y: 132), times: 2)
        await settle()
        check(!panel.isVisible && board.string(forType: .string) == clicked.text, "Double-click outputs clicked card")
        check(history.results.first?.id == clicked.id, "Double-click promotes clicked card")
        app.showPanel()
        history.layout = .compact
        await settle()
        snapshot(panel, "compact")
        check(panel.frame.height == 224, "Compact layout")
        await testResize(app)
        createProject(app)
        await settle()
        check(panel.isVisible && panel.isKeyWindow, "Restore shelf focus after project creation")
        if let project = history.library.projects.last {
            let selected = history.selected
            history.change { $0.pin(selected, to: project.id) }
            check(history.results.first?.id == clicked.id, "Pinned text available in the project")
        }
        key(panel, kVK_Space, text: " ")
        await settle()
        check(app.preview?.isVisible == true, "Space opens preview")
        if let preview = app.preview { snapshot(preview, "preview") }
        key(panel, kVK_Escape)
        check(panel.isVisible && app.preview == nil, "Escape leaves preview")
        history.show(nil)
        let quick = history.results[1]
        key(panel, kVK_ANSI_2, text: "2", modifiers: .command)
        check(!panel.isVisible && board.string(forType: .string) == quick.text, "Quick paste second item")
        check(history.results.first?.id == quick.id, "Quick paste promotes second item")
        await testList(app)
        await testPasteSpecial(app)
        await testStack(app)
        app.checkShortcuts()
        print("Shortcut status:", history.shortcutWarning ?? "both available")
        app.dismiss()
        if DirectPaste.enabled {
            await testReceiver(app, mode: .single)
            await testReceiver(app, mode: .special)
            await testReceiver(app, mode: .stack)
        } else {
            print("SKIP cross-process event test: no Accessibility permission")
        }
        app.showPanel()
        history.layout = .cards
        history.show(history.library.projects[1].id)
        await settle()
        snapshot(panel, "empty-project")
        app.dismiss()
        await testNarrowShelf(app)
    }

    private func testStack(_ app: AppController) async {
        let panel = app.panel
        let queue = history.results.prefix(3).map(\.id)
        history.stack.add(queue)
        app.showStackPanel()
        await settle()
        check(app.stackPanel?.isVisible == true, "Stack floats above the destination")
        if let stack = app.stackPanel { snapshot(stack, "stack") }
        let dragTypes = app.stackPanel?.contentView?.registeredDraggedTypes ?? []
        check(dragTypes.contains(.fileURL) && dragTypes.contains(.string), "Stack accepts file and text drags")
        app.screenChanged()
        await settle()
        check(history.stack.ids == queue && history.stack.state == .paused &&
              app.stackPanel?.frame.height == 50, "Sleep hides the stack contents and preserves the queue")
        if let stack = app.stackPanel { snapshot(stack, "stack-paused") }
        app.toggleStackPause()
        await settle()
        check(history.stack.ids == queue && history.stack.state == .collecting &&
              app.stackPanel?.frame.height ?? 0 > 100, "Resume shows the same stack in order")
        app.editStack()
        await settle()
        check(history.draft?.ids == queue && app.stackPanel?.isVisible == false, "Edit the floating stack as a draft")
        key(panel, kVK_Escape)
        await settle()
        check(history.stack.ids == queue && !panel.isVisible && app.stackPanel?.isVisible == true,
              "Cancel keeps the stack and returns to the destination")
        app.editStack()
        history.draft?.join(with: .tab)
        let expected = queue.compactMap { history.library.clips[$0]?.text }.joined(separator: "\t")
        history.stack.add([queue[0]])
        app.submitDraft(copyOnly: true)
        check(board.string(forType: .string) == expected && history.stack.ids == [queue[0]] &&
              history.stack.state == .paused, "Copy a stack draft and keep later entries with normal ⌘V")
        app.endStack()
        check(app.stackPanel?.isVisible == false, "End Stack hides the queue")
    }

    private func testSplitStack(_ app: AppController) async {
        guard #available(macOS 14.4, *) else { return }
        guard let id = history.add(.text("Sofie\tBerg\tLindenweg 2\r\n10115\tBerlin\tGermany")) else {
            check(false, "Prepare the address")
            return
        }
        defer { app.dismiss(); app.endStack() }
        history.change { $0.clips[id]?.title = "Home address" }
        let library = history.library
        let version = board.changeCount
        app.showPanel()
        history.reveal(id, in: nil)
        await settle()
        guard let menu = app.itemActionsMenu()?.item(withTitle: "Split into Stack")?.submenu,
              let index = menu.items.firstIndex(where: { $0.title == "By Tab and Line" }) else {
            check(false, "Offer to split a spreadsheet row")
            return
        }
        check(menu.item(withTitle: "By Line") != nil, "Offer whole lines as well as cells")
        menu.performActionForItem(at: index)
        await settle()
        let fields = ["Sofie", "Berg", "Lindenweg 2", "10115", "Berlin", "Germany"]
        check(app.stackPanel?.isVisible == true && history.stack.entries.compactMap(\.fragment) == fields,
              "Show all six fields in reading order")
        if let stack = app.stackPanel { snapshot(stack, "stack-split") }
        check(board.changeCount == version && history.library == library, "Split without changing the clipboard or original")
        app.editStack()
        await settle()
        check(history.draft?.text == fields.joined(separator: "\n"), "Edit split fields together")
        history.draft?.join(with: .comma)
        app.submitDraft(copyOnly: true)
        check(board.string(forType: .string) == fields.joined(separator: ", ") && history.stack.state == .closed,
              "Copy the joined fields and finish the stack")
    }

    func run(_ app: AppController) async {
        let group = CommandLine.arguments.dropFirst(2).first
        if group == nil || group == "keyboard" {
            testKeySafety(app)
            await testShelfShortcuts(app)
            await testItemActions(app)
            if group == "keyboard" {
                app.showPanel()
                await settle()
                await testProjectPicker(app)
                app.dismiss()
            }
        }
        if group == nil { await testShelf(app) }
        if group == nil || group == "previews" {
            await testLongMatch(app)
            await testMixedFormats(app)
            await testFilePreview(app)
            await testPDFPreview(app)
        }
        if group == nil || group == "settings" {
            await testPrivacy(app)
            await testCleanup(app)
            await testShortcuts(app)
        }
        if group == nil || group == "editor" {
            if group == "editor" {
                history.layout = .compact
                await testPasteSpecial(app)
            }
            await testSaveDraft(app)
            testSavedText(app)
        }
        if group == nil || group == "keyboard" { await testQuickSearch(app) }
        if group == "stack" { await testStack(app) }
        if group == nil || group == "stack" { await testSplitStack(app) }
        if let group, !["previews", "settings", "editor", "keyboard", "stack"].contains(group) { check(false, "Unknown smoke test group") }
        board.releaseGlobally()
        history.defaults.removePersistentDomain(forName: folder.lastPathComponent)
        try? FileManager.default.removeItem(at: folder)
        exit(failures == 0 ? 0 : 1)
    }
}
#endif

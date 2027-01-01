#if DEBUG
import AppKit
import Carbon

extension SmokeTest {
    func testTemplateFromSearch(_ app: AppController) async {
        let text = "Hi {{Guest}}, your ticket is ready. See you soon, {{Guest}}!"
        guard let id = history.add(.text(text)) else { check(false, "Save a template"); return }
        let version = board.changeCount
        let panel = app.panel
        app.showPanel()
        defer { app.dismiss() }
        await settle()
        panel.makeFirstResponder(app.search)
        guard let editor = app.search?.currentEditor() as? NSTextView else {
            check(false, "Focus template search")
            return
        }
        editor.insertText("is:template ticket", replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
        await settle()
        check(history.selected == [id], "Find the reusable message from the search field")
        snapshot(panel, "template-result")
        let timer = inDialog {
            guard let window = NSApp.modalWindow, let input = window.firstResponder as? NSTextView else {
                self.check(false, "Focus the guest field")
                NSApp.abortModal()
                return
            }
            input.insertText("Maya", replacementRange: input.selectedRange())
            self.key(window, kVK_Return, text: "\r")
        }
        key(panel, kVK_ANSI_F, text: "F", modifiers: [.shift, .command])
        await history.draft?.transformation?.value
        timer.invalidate()
        await settle()
        check(history.draft?.text == "Hi Maya, your ticket is ready. See you soon, Maya!" &&
              history.library.clips[id]?.text == text && board.changeCount == version,
              "Fill repeated fields from search without changing the saved reply or clipboard")
        key(panel, kVK_Escape)
        await settle()
        check(history.draft == nil && history.selected == [id] && history.filter.query == "is:template ticket",
              "Cancel returns to the template search")
    }

    func testPasteSpecial(_ app: AppController) async {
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
        draft.transform(.upper)
        await draft.transformation?.value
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

    func testSaveDraft(_ app: AppController) async {
        // Earlier groups can leave a file, an image or a project at the top.
        guard let first = history.add(.text("Check opening times.")),
              let second = history.add(.text("Send the proofs.")) else {
            check(false, "Save the two draft sources")
            return
        }
        app.showPanel()
        defer { app.dismiss() }
        history.select(second)
        history.select(first, toggle: true)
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
        await testDraftFields(app, editor: editor)
        editor.insertText("Save for the next edition", replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
        key(panel, kVK_ANSI_S, text: "s", modifiers: .command)
        await settle()
        check(history.draft == nil && panel.isVisible && history.results.first?.text == "Save for the next edition"
              && history.cursor == history.results.first?.id && board.changeCount == version,
              "Command S saves and selects a new clip without pasting")
        key(panel, kVK_ANSI_Z, text: "z", modifiers: .command)
        check(history.library == original, "Undo Save Clip leaves all original items unchanged")
    }

    func testResumeDraft(_ app: AppController) async {
        let panel = app.panel
        let version = board.changeCount
        let original = history.library
        let layout = history.layout
        history.layout = .list
        app.showPanel()
        defer { app.dismiss(); history.layout = layout }
        key(panel, kVK_Return, text: "\r", modifiers: .option)
        await settle()
        guard let editor = panel.firstResponder as? ClipTextView else {
            check(false, "Start a draft to resume")
            return
        }
        let prefix = String(repeating: "Opening day checklist\n", count: 100) + "Review the "
        let edit = prefix + "proofs"
        let range = NSRange(location: prefix.utf16.count, length: 6)
        editor.insertText(edit, replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
        editor.setSelectedRange(range)
        app.toggle()
        await settle()
        app.toggle()
        await settle()
        check(history.draft == nil && history.heldDraft != nil && panel.isVisible,
              "Reopening the shelf does not reveal the draft")
        let cancel = inDialog {
            if let window = NSApp.modalWindow { self.snapshot(window, "draft-removal") }
            NSApp.stopModal(withCode: .alertSecondButtonReturn)
        }
        key(panel, kVK_Delete)
        check(!cancel.isValid && history.library == original && history.heldDraft?.draft.text == edit,
              "Cancel deleting a draft source without losing the unfinished text")
        cancel.invalidate()
        guard history.heldDraft != nil else { return }
        key(panel, kVK_Return, text: "\r", modifiers: [.option, .shift])
        await settle()
        let resumed = history.draft?.finder.editor
        check(resumed?.string == edit && resumed?.selectedRange() == range && history.heldDraft == nil,
              "Resume the edited draft and its text selection")
        key(panel, kVK_ANSI_X, text: "x")
        check(panel.firstResponder === resumed && history.draft?.text == prefix + "x",
              "Typing immediately replaces the selection after resuming from List")
        app.toggle()
        app.activityChanged(.init(name: NSWorkspace.willSleepNotification))
        app.activityChanged(.init(name: NSWorkspace.didWakeNotification))
        check(history.heldDraft == nil && history.draft == nil && history.library == original && board.changeCount == version,
              "Sleep drops the interrupted edit without changing the library or clipboard")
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
        let frame = panel.frame
        field.setSelectedRange(NSRange(location: 1, length: 2))
        panel.setFrame(NSRect(x: frame.minX, y: frame.minY, width: 540, height: 320), display: true)
        await settle()
        check(panel.firstResponder === field && field.selectedRange() == NSRange(location: 1, length: 2)
              && panel.frame.height == 320 && !editor.visibleRect.isEmpty,
              "Keep the active Find field and selection on a narrow shelf")
        panel.setFrame(frame, display: true)
        await settle()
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

        // A busy event loop can put several actions into one automatic undo group.
        let suffix = "\nCafé · 東京 🌅"
        editor.insertText(suffix, replacementRange: NSRange(location: text.utf16.count, length: 0))
        finder.find(restart: true)
        finder.replace()
        finder.replace()
        let both = editor.string
        editor.insertText("!", replacementRange: NSRange(location: both.utf16.count, length: 0))
        editor.undoManager?.undo()
        check(editor.string == both && history.draft?.text == editor.string,
              "Undo typing after a replacement without changing the replacement")
        editor.undoManager?.undo()
        check(editor.string == once + suffix && history.draft?.text == editor.string,
              "Undo only the most recent of two quick replacements")
        editor.undoManager?.undo()
        check(editor.string == text + suffix && history.draft?.text == editor.string,
              "Undo a replacement without losing recent typing")
        editor.undoManager?.redo()
        check(editor.string == once + suffix && history.draft?.text == editor.string,
              "Redo one replacement without changing other edits")
    }

    private func testDraftFields(_ app: AppController, editor: ClipTextView) async {
        let version = board.changeCount
        let original = history.library
        let panel = app.panel
        let fields = (1...10).map { "{{Guest \($0)}}" }.joined(separator: ", ")
        let names = (1...10).map { "Name \($0)" }.joined(separator: ", ")
        let template = "Guest list\n\(fields)\nHost: {{Guest 2}}"
        editor.applyDraftEdit(template, in: NSRange(location: 0, length: editor.string.utf16.count))
        let timer = inDialog {
            guard let window = NSApp.modalWindow else { return }
            for i in 1...10 {
                if i > 1 { self.key(window, kVK_Tab, text: "\t") }
                guard let input = window.firstResponder as? NSTextView, input.isFieldEditor else {
                    self.check(false, "Tab reaches field \(i)")
                    NSApp.abortModal()
                    return
                }
                input.insertText("Name \(i)", replacementRange: input.selectedRange())
            }
            self.key(window, kVK_Tab, text: "\t", modifiers: .shift)
            self.check((window.firstResponder as? NSTextView)?.string == "Name 9",
                       "Shift-Tab goes back after scrolling through fields")
            self.key(window, kVK_Return, text: "\r")
        }
        key(panel, kVK_ANSI_F, text: "F", modifiers: [.shift, .command])
        await history.draft?.transformation?.value
        timer.invalidate()
        await settle()
        check(editor.string == "Guest list\n\(names)\nHost: Name 2" && history.draft?.text == editor.string &&
              panel.firstResponder === editor, "Fill repeated fields once and return to the draft")
        key(panel, kVK_ANSI_Z, text: "z", modifiers: .command)
        check(editor.string == template && history.library == original && board.changeCount == version,
              "Undo field values together without changing the saved clips or clipboard")
    }

    func testSavedText(_ app: AppController) {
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
                let revision = board.changeCount
                NSApp.sendAction(#selector(NSText.copy(_:)), to: view, from: NSMenuItem())
                check(board.changeCount != revision && board.data(forType: .rtf) != nil,
                      "Copy from the saved editor menu preserves rich text")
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
}
#endif

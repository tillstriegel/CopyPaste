import AppKit
import Carbon

// Use the same transient copy for shortcuts and the text field's context menu.
// The standard field editor would add searches and draft values to History.
final class CopyPasteApplication: NSApplication {
    override func sendAction(_ action: Selector, to target: Any?, from sender: Any?) -> Bool {
        let cut = action == #selector(NSText.cut(_:))
        if cut || action == #selector(NSText.copy(_:)),
           let app = delegate as? AppController,
           let text = (target ?? self.target(forAction: action, to: nil, from: sender)) as? NSTextView,
           app.copyTextSelection(text, cut: cut) { return true }
        return super.sendAction(action, to: target, from: sender)
    }
}

extension AppController {
    fileprivate func copyTextSelection(_ field: NSTextView, cut: Bool) -> Bool {
        guard let window = field.window, window === panel || window === preview ||
              (dialogOpen && window === NSApp.modalWindow && !(window is NSSavePanel)) else { return false }
        if let editor = field as? ClipTextView {
            if cut { editor.cut(nil) } else { editor.copy(nil) }
            return true
        }
        guard field.isFieldEditor else { return false }
        let range = field.selectedRange()
        guard range.length > 0, !field.hasMarkedText(), !(field.delegate is NSSecureTextField),
              !cut || field.isEditable else { return true }
        let value = (field.string as NSString).substring(with: range)
        if history.copyFromEditor(NSAttributedString(string: value), rich: false), cut {
            field.breakUndoCoalescing()
            field.separateUndoStep()
            field.insertText("", replacementRange: range)
            field.breakUndoCoalescing()
        }
        return true
    }

    func keyDown(_ event: NSEvent) -> Bool {
        let code = Int(event.keyCode)
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        let command = flags.contains(.command)
        let shift = flags.contains(.shift)
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        let enter = code == kVK_Return || code == kVK_ANSI_KeypadEnter
        if dialogOpen, let modal = NSApp.modalWindow, event.window === modal {
            if let editor = modal.delegate as? ImageEditor {
                return editor.handleKey(key, code: code, modifiers: flags, repeating: event.isARepeat)
            }
            if let table = modal.firstResponder as? NSTableView, let review = table.delegate as? ProjectReview {
                if flags.isEmpty && enter {
                    if !event.isARepeat { modal.defaultButtonCell?.performClick(nil) }
                    return true
                }
                return flags == .command && review.handleCommand(key, repeating: event.isARepeat)
            }
            guard let text = modal.firstResponder as? NSTextView, !text.hasMarkedText() else { return false }
            if let input = text.delegate as? NSTextField, let form = input.superview as? DraftFieldForm {
                if code == kVK_Tab, flags.isEmpty || flags == .shift {
                    return event.isARepeat || form.move(from: input, backwards: shift)
                }
                if flags.isEmpty && enter {
                    if !event.isARepeat { modal.defaultButtonCell?.performClick(nil) }
                    return true
                }
            }
            guard command, flags.isDisjoint(with: [.control, .option]) else { return false }
            if text.delegate is NSSecureTextField, key == "c" || key == "x" { return true }
            if text is ClipTextView, enter, !shift {
                if !event.isARepeat { modal.defaultButtonCell?.performClick(nil) }
                return true
            }
            return handleTextCommand(key, shift: shift, in: text)
        }
        if let shortcut = history.recordingShortcut, let preferences, event.window === preferences {
            if event.isARepeat { return true }
            if code == kVK_Escape { stopRecording() }
            else if let chord = KeyChord.recorded(from: event, for: shortcut) { setShortcut(shortcut, to: chord) }
            else if shortcut.isShelf { history.shortcutError = "Press ⌘ and a letter, or add another modifier." }
            else { history.shortcutError = "Press a letter or number with ⌘ or ⌃ and one more modifier." }
            return true
        }
        guard panel.isVisible, !dialogOpen, let window = event.window, window === panel || window === preview else { return false }
        let editing = search?.currentEditor() != nil
        let textView = window.firstResponder as? NSTextView
        if textView?.hasMarkedText() == true { return false }
        if history.draft == nil, history.projectPicker == nil,
           let chord = history.bindings.active(.stack), code == chord.key, KeyChord.recorded(from: event)?.matches(chord) == true {
            if !event.isARepeat { handleShortcut(.stack) }
            return true
        }
        if history.draft == nil, let shortcut = history.bindings.shelfCommand(for: event) {
            if event.isARepeat { return true }
            return performShelfShortcut(shortcut, editing: editing)
        }
        guard !flags.contains(.control), !(command && flags.contains(.option)) else { return false }
        if code == kVK_Escape && !flags.isEmpty { return false }
        if command {
            switch key {
            case "+", "=": resizeShelf(by: 40); return true
            case "-": resizeShelf(by: -40); return true
            case "0" where !shift: resizeShelf(by: 0); return true
            default: break
            }
        }
        // Navigation, resizing and text input can repeat. A held key must not
        // act on the next clip or submit a newly opened editor.
        if event.isARepeat {
            let typing = editing || history.draft != nil
            switch code {
            case kVK_LeftArrow, kVK_RightArrow, kVK_UpArrow, kVK_DownArrow: break
            case kVK_Escape, kVK_Tab: return true
            case kVK_Return, kVK_ANSI_KeypadEnter: if command || history.draft == nil { return true }
            case kVK_Delete, kVK_ForwardDelete, kVK_Space: if !typing { return true }
            default:
                if command && (!typing || key == "f" || key == "s" || KeyChord.quickPasteKeys.contains(code)) { return true }
            }
        }
        if let draft = history.draft {
            if code == kVK_Escape {
                if draft.finder.visible { draft.finder.toggle() }
                else { cancelDraft() }
                return true
            }
            if flags == .command && key == "f" { draft.finder.toggle(); return true }
            if flags == [.command, .shift] && key == "f" { fillDraftFields(); return true }
            if command && key == "g" && draft.finder.visible { draft.finder.find(backwards: shift); return true }
            if flags == .command && key == "s" {
                if history.saveDraft() { panel.makeFirstResponder(nil) }
                return true
            }
            if flags == .command && enter {
                submitDraft(copyOnly: !history.directPasteEnabled)
                return true
            }
            return command && handleTextCommand(key, shift: shift, in: textView)
        }
        if let picker = history.projectPicker {
            guard !flags.contains(.option) else { return false }
            switch code {
            case kVK_Escape: closeProjects()
            case kVK_Return, kVK_ANSI_KeypadEnter:
                guard flags.isEmpty else { return false }
                chooseProject()
            case kVK_UpArrow, kVK_DownArrow:
                let projects = history.library.projects
                let step = command ? projects.count : 1
                picker.move(code == kVK_UpArrow ? -step : step, in: projects)
            default:
                guard command else { return false }
                if key == "f" && !shift { panel.makeFirstResponder(search) }
                else { return handleTextCommand(key, shift: shift, in: textView) }
            }
            return true
        }
        if enter && flags == [.shift, .option] {
            resumeDraft()
            return true
        }
        if flags == [.shift, .command] && key == "f" && history.bindings.canFillFieldsFromShelf {
            if event.isARepeat { return true }
            history.finishSearch()
            if history.canFillFields { showPasteSpecial(history.selected, fillFields: true) }
            return true
        }
        if code == kVK_UpArrow || code == kVK_DownArrow { history.finishSearch() }
        if flags == .option, code == kVK_UpArrow || code == kVK_DownArrow {
            let host = preview ?? panel
            if let view = host.textPreview, view.window === host, let move = view.moveMatch {
                move(code == kVK_UpArrow)
                return true
            }
        }
        if code == kVK_Escape {
            if preview != nil { closePreview() }
            else if editing || history.filter != Filter() {
                history.filter = Filter()
                panel.makeFirstResponder(nil)
            } else { dismiss() }
            return true
        }
        if enter {
            if flags == .command {
                enqueue(history.selectionForPaste(), keepSearching: true)
            } else if flags == .option {
                history.finishSearch()
                showPasteSpecial(history.selected)
            } else if flags.isEmpty || flags == .shift {
                pasteSelection(format: shift ? .plain : .automatic)
            } else { return false }
            return true
        }
        if command, let index = KeyChord.quickPasteKeys.firstIndex(of: code) {
            return pasteSelection(at: index, format: shift ? .plain : .automatic)
        }
        if editing && history.layout == .list && !flags.contains(.option) && (code == kVK_UpArrow || code == kVK_DownArrow) {
            let step = command ? history.results.count : 1
            history.move(code == kVK_UpArrow ? -step : step, extend: shift)
            return true
        }
        if (code == kVK_Tab || (editing && code == kVK_DownArrow)) && (flags.isEmpty || flags == .shift) {
            if editing { history.finishSearch() }
            panel.makeFirstResponder(editing ? nil : search)
            return true
        }
        if flags == .command && key == "f" {
            if editing { showFilters() } else { panel.makeFirstResponder(search) }
            return true
        }
        if editing {
            return command && handleTextCommand(key, shift: shift, in: textView)
        }
        if flags == .command, let preview = textView as? ClipTextView, !preview.isEditable {
            if key == "a" { preview.selectAll(nil); return true }
            if key == "c" && preview.selectedRange().length > 0 {
                if preview.copySelection() { dismiss() }
                return true
            }
        }
        if flags == .command, let pdf = (window as? ShelfPanel)?.pdfPreview,
           let focus = window.firstResponder as? NSView, focus === pdf || focus.isDescendant(of: pdf) {
            if key == "a" { pdf.selectAll(nil); return true }
            if key == "c" && pdf.currentSelection != nil {
                if pdf.copySelection() { dismiss() }
                return true
            }
        }
        if command {
            switch code {
            case kVK_LeftArrow, kVK_RightArrow:
                if shift {
                    guard code == kVK_LeftArrow, textView == nil, history.project != nil else { return false }
                    closePreview()
                    history.show(nil)
                    return true
                }
                closePreview()
                history.cycle(code == kVK_LeftArrow ? -1 : 1)
            case kVK_UpArrow, kVK_DownArrow:
                history.move(code == kVK_UpArrow ? -history.results.count : history.results.count, extend: shift)
            default:
                guard !shift || key == "z" else { return false }
                switch key {
                case "a": history.selectAll()
                case "c": paste(history.selected, copyOnly: true)
                case "z": shift ? history.redo() : history.undo()
                case ",": settings()
                case "q": quit()
                default: return false
                }
            }
            return true
        }
        switch code {
        case kVK_LeftArrow, kVK_UpArrow, kVK_RightArrow, kVK_DownArrow:
            guard !flags.contains(.option) else { return false }
            history.move(code == kVK_LeftArrow || code == kVK_UpArrow ? -1 : 1, extend: shift)
        case kVK_Space:
            guard flags.isEmpty else { return false }
            if preview != nil { closePreview() }
            else if let id = history.cursor { showPreview(id) }
        case kVK_Delete, kVK_ForwardDelete:
            guard flags.isEmpty else { return false }
            remove(history.selected)
        default:
            guard !event.modifierFlags.contains(.function),
                  let text = event.characters, !text.isEmpty else { return false }
            panel.makeFirstResponder(search)
            search?.currentEditor()?.insertText(text)
        }
        return true
    }

    private func performShelfShortcut(_ key: Shortcut, editing: Bool) -> Bool {
        if let picker = history.projectPicker {
            switch key {
            case .findProject: picker.mode = .open
            case .pin where !picker.selection.isEmpty: picker.mode = .pin
            case .moveToProject where !picker.selection.isEmpty: picker.mode = .move
            case .newProject: createFromPicker()
            default: return false
            }
            return true
        }
        switch key {
        case .findProject: showProjects(.open)
        case .pin: showProjects(.pin)
        case .moveToProject: showProjects(.move)
        case .itemActions:
            if #available(macOS 14.4, *) { showItemActions() }
        case .toggleList:
            closePreview()
            history.toggleList()
        default:
            guard !editing else { return false }
            switch key {
            case .newText: editText(nil)
            case .newProject: editProject()
            case .rename: if let id = history.cursor { rename(id) }
            case .edit: if let id = history.cursor { editItem(id) }
            case .open: if let id = history.cursor { open(id) }
            case .reveal:
                if let id = history.cursor, let clip = history.library.clips[id] {
                    let project = history.library.projects.first { $0.members.contains(id) }
                    history.reveal(id, in: clip.inHistory ? nil : project?.id)
                }
            case .pauseOnShelf: togglePause()
            default: return false
            }
        }
        return true
    }

    private func handleTextCommand(_ key: String, shift: Bool, in textView: NSTextView?) -> Bool {
        guard let textView, !shift || key == "z" else { return false }
        if key == "c" || key == "x", copyTextSelection(textView, cut: key == "x") { return true }
        switch key {
        case "a": textView.selectAll(nil)
        case "c": textView.copy(nil)
        case "v": textView.paste(nil)
        case "x": textView.cut(nil)
        case "z": shift ? textView.undoManager?.redo() : textView.undoManager?.undo()
        default: return false
        }
        return true
    }

    func remove(_ ids: [UUID]) {
        closePreview()
        history.remove(Set(ids), decide: confirmRemoval)
    }

    func open(_ id: UUID) {
        guard let kind = history.library.clips[id]?.kind, kind == .file || kind == .link else { return }
        let capture: Capture
        do { capture = try history.capture(id) }
        catch { history.notice = error.localizedDescription; return }
        if kind == .link {
            guard capture.clip.kind == .link, let url = Capture.webURL(capture.clip.text), NSWorkspace.shared.open(url) else {
                history.notice = "Could not open this link."
                return
            }
            dismiss()
        } else {
            let files = capture.payload.fileURLs
            guard !files.isEmpty else {
                history.notice = "Finder needs a local path for each file."
                return
            }
            dismiss()
            NSWorkspace.shared.activateFileViewerSelecting(files)
        }
    }

    func showFilters() {
        guard let search else { return }
        let origin = NSPoint(x: search.bounds.maxX + 8, y: search.isFlipped ? search.bounds.maxY + 4 : -4)
        filterMenu().popUp(positioning: nil, at: origin, in: search)
    }

    func filterMenu() -> NSMenu {
        let menu = NSMenu()
        let current = history.filter
        func item(_ title: String, applying filter: Filter, checked: Bool = false) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: #selector(applyFilter(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = filter
            item.state = checked ? .on : .off
            return item
        }
        @discardableResult
        func choices<Value: Equatable>(_ title: String, all: String, values: [(Value, String)],
                                       key: WritableKeyPath<Filter, Value?>) -> NSMenu {
            let parent = menu.addItem(withTitle: title, action: nil, keyEquivalent: "")
            let options = NSMenu(title: title)
            parent.submenu = options
            let selected = current[keyPath: key]
            var cleared = current
            cleared[keyPath: key] = nil
            options.addItem(item(all, applying: cleared, checked: selected == nil))
            for (value, label) in values {
                var next = current
                next[keyPath: key] = selected == value ? nil : value
                options.addItem(item(label, applying: next, checked: selected == value))
            }
            return options
        }
        var pinned = current
        pinned.pinnedOnly.toggle()
        menu.addItem(item("Pinned Only", applying: pinned, checked: current.pinnedOnly))
        var templates = current
        templates.templatesOnly.toggle()
        menu.addItem(item("Templates Only", applying: templates, checked: current.templatesOnly))
        choices("Type", all: "All types", values: Kind.allCases.map { ($0, $0.rawValue) }, key: \.kind)
        choices("Application", all: "All apps", values: history.library.sourceOptions(including: current.source), key: \.source)
        let copied = choices("Copied", all: "Any time", values: current.copyPeriods(), key: \.period)
        copied.addItem(.separator())
        copied.addItem(withTitle: "Choose Dates…", action: #selector(chooseCopyDates), keyEquivalent: "").target = self
        if current.hasFilters {
            menu.addItem(.separator())
            menu.addItem(item("Clear Filters", applying: Filter(query: current.query)))
        }
        return menu
    }

    @objc private func applyFilter(_ sender: NSMenuItem) {
        if let filter = sender.representedObject as? Filter { history.filter = filter }
    }
}

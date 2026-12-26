import AppKit
import Carbon

extension AppController {
    func keyDown(_ event: NSEvent) -> Bool {
        if dialogOpen, let modal = NSApp.modalWindow, event.window === modal,
           let text = modal.firstResponder as? NSTextView, !text.hasMarkedText(),
           event.modifierFlags.contains(.command), event.modifierFlags.isDisjoint(with: [.control, .option]) {
            if text is ClipTextView, [kVK_Return, kVK_ANSI_KeypadEnter].contains(Int(event.keyCode)) {
                if !event.isARepeat { modal.defaultButtonCell?.performClick(nil) }
                return true
            }
            return handleTextCommand(event.charactersIgnoringModifiers?.lowercased() ?? "",
                                     shift: event.modifierFlags.contains(.shift), in: text)
        }
        if let shortcut = history.recordingShortcut, let preferences, event.window === preferences {
            if event.isARepeat { return true }
            if Int(event.keyCode) == kVK_Escape { stopRecording() }
            else if let chord = KeyChord.recorded(from: event, for: shortcut) { setShortcut(shortcut, to: chord) }
            else { history.shortcutError = "Press a letter or number with ⌘ or ⌃ and one more modifier." }
            return true
        }
        guard panel.isVisible, !dialogOpen, event.window == panel || event.window == preview else { return false }
        let code = Int(event.keyCode)
        let flags = event.modifierFlags
        let command = flags.contains(.command)
        let shift = flags.contains(.shift)
        let editing = search?.currentEditor() != nil
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        let textView = event.window?.firstResponder as? NSTextView
        if textView?.hasMarkedText() == true { return false }
        if command && flags.isDisjoint(with: [.control, .option]) {
            switch key {
            case "+", "=": resizeShelf(by: 40); return true
            case "-": resizeShelf(by: -40); return true
            case "0" where !shift: resizeShelf(by: 0); return true
            default: break
            }
        }
        if let draft = history.draft {
            if code == kVK_Escape {
                if draft.finder.visible { draft.finder.toggle() }
                else { cancelDraft() }
                return true
            }
            if command && key == "f" { draft.finder.toggle(); return true }
            if command && key == "g" && draft.finder.visible { draft.finder.find(backwards: shift); return true }
            if command && key == "s" {
                if history.saveDraft() { panel.makeFirstResponder(nil) }
                return true
            }
            if command && (code == kVK_Return || code == kVK_ANSI_KeypadEnter) {
                submitDraft(copyOnly: !DirectPaste.enabled)
                return true
            }
            return command && handleTextCommand(key, shift: shift, in: textView)
        }
        if let picker = history.projectPicker {
            switch code {
            case kVK_Escape: closeProjects()
            case kVK_Return, kVK_ANSI_KeypadEnter: chooseProject()
            case kVK_UpArrow, kVK_DownArrow:
                let projects = history.library.projects
                let step = command ? projects.count : 1
                picker.move(code == kVK_UpArrow ? -step : step, in: projects)
            default:
                guard command else { return false }
                switch key {
                case "p": picker.mode = .open
                case "d" where !picker.selection.isEmpty: picker.mode = .pin
                case "f": panel.makeFirstResponder(search)
                case "n" where shift: createFromPicker()
                default: return handleTextCommand(key, shift: shift, in: textView)
                }
            }
            return true
        }
        if command && flags.isDisjoint(with: [.control, .option, .shift]) && (key == "p" || key == "d") {
            showProjects(key == "d" ? .pin : .open)
            return true
        }
        if flags.contains(.option), flags.isDisjoint(with: [.command, .shift, .control]),
           code == kVK_UpArrow || code == kVK_DownArrow {
            let host = preview as? ShelfPanel ?? panel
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
        if code == kVK_Return || code == kVK_ANSI_KeypadEnter {
            if flags.contains(.option) { showPasteSpecial(history.selected) }
            else { paste(history.selected, plain: shift) }
            return true
        }
        if command && flags.isDisjoint(with: [.control, .option, .shift]) && key == "l" {
            closePreview()
            history.toggleList()
            return true
        }
        if command && flags.isDisjoint(with: [.control, .option]) {
            if let index = KeyChord.quickPasteKeys.firstIndex(of: code), history.results.indices.contains(index) {
                paste([history.results[index].id], plain: shift)
                return true
            }
        }
        if editing && history.layout == .list && (code == kVK_UpArrow || code == kVK_DownArrow) {
            let step = command ? history.results.count : 1
            history.move(code == kVK_UpArrow ? -step : step, extend: shift)
            return true
        }
        if code == kVK_Tab || (editing && code == kVK_DownArrow) {
            panel.makeFirstResponder(editing ? nil : search)
            return true
        }
        if command && key == "f" {
            if editing { showFilters() } else { panel.makeFirstResponder(search) }
            return true
        }
        if editing {
            return command && handleTextCommand(key, shift: shift, in: textView)
        }
        if let chord = history.bindings.active(.stack), code == chord.key, KeyChord.recorded(from: event)?.matches(chord) == true {
            enqueue(history.selected)
            return true
        }
        if command, !shift, let preview = textView as? ClipTextView, !preview.isEditable {
            if key == "a" { preview.selectAll(nil); return true }
            if key == "c" && preview.selectedRange().length > 0 {
                if preview.copySelection() { dismiss() }
                return true
            }
        }
        if command, !shift, let pdf = (event.window as? ShelfPanel)?.pdfPreview,
           let focus = event.window?.firstResponder as? NSView, focus === pdf || focus.isDescendant(of: pdf) {
            if key == "a" { pdf.selectAll(nil); return true }
            if key == "c" && pdf.currentSelection != nil {
                if pdf.copySelection() { dismiss() }
                return true
            }
        }
        if command {
            switch code {
            case kVK_LeftArrow, kVK_RightArrow:
                closePreview()
                history.cycle(code == kVK_LeftArrow ? -1 : 1)
            case kVK_UpArrow, kVK_DownArrow:
                history.move(code == kVK_UpArrow ? -history.results.count : history.results.count, extend: shift)
            default:
                switch key {
                case "a": history.selectAll()
                case "c" where !shift: paste(history.selected, copyOnly: true)
                case "n": shift ? editProject() : editText(nil)
                case "r": if let id = history.cursor { rename(id) }
                case "e": if let id = history.cursor { editText(id) }
                case "o": if let id = history.cursor { open(id) }
                case "g":
                    if let id = history.cursor, let clip = history.library.clips[id] {
                        let project = history.library.projects.first { $0.members.contains(id) }
                        history.reveal(id, in: clip.inHistory ? nil : project?.id)
                    }
                case "z": shift ? history.redo() : history.undo()
                case "t": togglePause()
                case ",": settings()
                case "q": quit()
                default: return false
                }
            }
            return true
        }
        switch code {
        case kVK_LeftArrow, kVK_UpArrow: history.move(-1, extend: shift)
        case kVK_RightArrow, kVK_DownArrow: history.move(1, extend: shift)
        case kVK_Space:
            if preview != nil { closePreview() }
            else if let id = history.cursor { showPreview(id) }
        case kVK_Delete, kVK_ForwardDelete: remove(history.selected)
        default:
            guard !flags.contains(.control), !flags.contains(.function),
                  let text = event.characters, !text.isEmpty else { return false }
            panel.makeFirstResponder(search)
            search?.currentEditor()?.insertText(text)
        }
        return true
    }

    private func handleTextCommand(_ key: String, shift: Bool, in textView: NSTextView?) -> Bool {
        guard let textView else { return false }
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
        if let project = history.project { history.change { $0.unpin(Set(ids), from: project) } }
        else { history.change { $0.delete(Set(ids)) } }
    }

    func open(_ id: UUID) {
        guard let capture = try? history.capture(id) else { return }
        if capture.clip.kind == .link, let url = Capture.webURL(capture.clip.text) {
            dismiss()
            NSWorkspace.shared.open(url)
        } else if capture.clip.kind == .file {
            let files = capture.payload.fileURLs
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
        func choices<Value: Equatable>(_ title: String, all: String, values: [(Value, String)],
                                       key: WritableKeyPath<Filter, Value?>) {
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
        }
        var pinned = current
        pinned.pinnedOnly.toggle()
        menu.addItem(item("Pinned Only", applying: pinned, checked: current.pinnedOnly))
        choices("Type", all: "All types", values: Kind.allCases.map { ($0, $0.rawValue) }, key: \.kind)
        choices("Application", all: "All apps", values: history.library.sourceOptions(including: current.source), key: \.source)
        choices("Copied", all: "Any time", values: [1, 7, 30].map { ($0, Filter.period($0)) }, key: \.days)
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

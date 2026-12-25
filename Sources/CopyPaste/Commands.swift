import AppKit
import Carbon

extension AppController {
    func keyDown(_ event: NSEvent) -> Bool {
        guard panel.isVisible, !dialogOpen, event.window == panel || event.window == preview else { return false }
        let code = Int(event.keyCode)
        let flags = event.modifierFlags
        let command = flags.contains(.command)
        let shift = flags.contains(.shift)
        let editing = search?.currentEditor() != nil
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        if editing, (search?.currentEditor() as? NSTextView)?.hasMarkedText() == true { return false }
        if code == kVK_Escape {
            if preview != nil { closePreview() }
            else if editing || history.filter != Filter() {
                history.filter = Filter()
                panel.makeFirstResponder(nil)
            } else { dismiss() }
            return true
        }
        if code == kVK_Return || code == kVK_ANSI_KeypadEnter {
            paste(history.selected, plain: shift)
            return true
        }
        if command && key == "l" {
            closePreview()
            history.toggleList()
            return true
        }
        if command {
            let numbers = [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5,
                           kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9]
            if let index = numbers.firstIndex(of: code), history.results.indices.contains(index) {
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
            if command, let action = ["a": #selector(NSText.selectAll(_:)), "c": #selector(NSText.copy(_:)),
                                      "v": #selector(NSText.paste(_:)), "x": #selector(NSText.cut(_:))][key] {
                return NSApp.sendAction(action, to: nil, from: nil)
            }
            return false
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
                case "c": shift ? enqueue(history.selected) : paste(history.selected, copyOnly: true)
                case "n": shift ? editProject() : editText(nil)
                case "r": if let id = history.cursor { rename(id) }
                case "e": if let id = history.cursor { editText(id) }
                case "o": if let id = history.cursor { open(id) }
                case "g":
                    if let id = history.cursor, let clip = history.library.clips[id] {
                        let project = history.library.projects.first { $0.members.contains(id) }
                        history.reveal(id, in: clip.inHistory ? nil : project?.id)
                    }
                case "z": history.undo()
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
        let menu = filterMenu()
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: -4), in: search)
    }

    private func filterMenu() -> NSMenu {
        let menu = NSMenu()
        for kind in Kind.allCases {
            let item = menu.addItem(withTitle: kind.rawValue, action: #selector(filterKind(_:)), keyEquivalent: "")
            item.target = self
            item.state = history.filter.kind == kind ? .on : .off
        }
        menu.addItem(.separator())
        let pinned = menu.addItem(withTitle: "Pinned Only", action: #selector(togglePinned), keyEquivalent: "")
        pinned.target = self
        pinned.state = history.filter.pinnedOnly ? .on : .off
        let clear = menu.addItem(withTitle: "Clear Filters", action: #selector(resetFilters), keyEquivalent: "")
        clear.target = self
        return menu
    }

    @objc private func filterKind(_ sender: NSMenuItem) {
        let kind = Kind(rawValue: sender.title)
        history.filter.kind = history.filter.kind == kind ? nil : kind
    }

    @objc private func togglePinned() { history.filter.pinnedOnly.toggle() }

    @objc private func resetFilters() { history.filter = Filter() }
}

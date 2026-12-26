import AppKit
import SwiftUI

extension AppController {
    @discardableResult
    func prompt(_ title: String, message: String = "", action: String,
                accessory: NSView? = nil, responder: NSView? = nil, destructive: Bool = false) -> Bool {
        closePreview()
        dialogOpen = true
        updateStack()
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.accessoryView = accessory
        let confirm = alert.addButton(withTitle: action)
        confirm.hasDestructiveAction = destructive
        alert.addButton(withTitle: "Cancel")
        alert.window.level = .popUpMenu
        alert.window.initialFirstResponder = responder
        if let responder { alert.window.makeFirstResponder(responder) }
        let result = alert.runModal()
        dialogOpen = false
        if panel.isVisible { panel.makeKeyAndOrderFront(nil) }
        updateStack()
        return result == .alertFirstButtonReturn
    }

    private func input(_ value: String, placeholder: String) -> NSTextField {
        let field = NSTextField(string: value)
        field.placeholderString = placeholder
        field.frame = NSRect(x: 0, y: 0, width: 290, height: 24)
        field.selectText(nil)
        return field
    }

    func editProject(_ original: Project? = nil, pin ids: [UUID] = [], initialName: String = "") {
        let field = input(original?.name ?? initialName, placeholder: "Project name")
        let colors = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 290, height: 26))
        for (i, name) in Palette.names.enumerated() {
            colors.addItem(withTitle: name)
            let dot = NSImage(size: NSSize(width: 14, height: 14), flipped: false) { bounds in
                Palette.colors[i].setFill()
                NSBezierPath(ovalIn: bounds.insetBy(dx: 1, dy: 1)).fill()
                return true
            }
            colors.lastItem?.image = dot
        }
        colors.selectItem(at: original?.color ?? history.library.projects.count % Palette.names.count)
        let group = NSView(frame: NSRect(x: 0, y: 0, width: 290, height: 62))
        field.frame.origin.y = 36
        group.addSubview(field)
        group.addSubview(colors)
        guard prompt(original == nil ? "New Project" : "Edit Project",
                     action: original == nil ? "Create" : "Save", accessory: group, responder: field) else { return }
        let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { history.notice = "Enter a project name."; return }
        var project = original ?? Project(name: name, color: 0)
        project.name = name
        project.color = colors.indexOfSelectedItem
        let saved = history.change { library in
            if let i = library.projects.firstIndex(where: { $0.id == project.id }) {
                library.projects[i].name = name
                library.projects[i].color = project.color
            } else { library.projects.append(project) }
            library.addToProject(ids, to: project.id)
        }
        if saved && original == nil {
            if history.projectPicker != nil { closeProjects() }
            history.show(project.id)
        }
    }

    func deleteProject(_ project: Project) {
        if prompt("Delete “\(project.name)”?", message: "Items in history or another project stay there. Items saved only here will be deleted.",
                  action: "Delete", destructive: true) {
            history.change { $0.removeProject(project.id) }
        }
    }

    func rename(_ id: UUID) {
        guard let clip = history.library.clips[id] else { return }
        let field = input(clip.title, placeholder: clip.kind.rawValue)
        if prompt("Rename Item", action: "Save", accessory: field, responder: field) {
            history.change { $0.clips[id]?.title = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) }
        }
    }

    func editText(_ id: UUID?) {
        let capture: Capture?
        do { capture = try id.map(history.capture) }
        catch { history.notice = error.localizedDescription; return }
        guard capture?.clip.canPasteText != false else {
            history.notice = "Choose a text item to edit."
            return
        }
        let rich = capture?.clip.kind == .rich
        let scroll = ClipTextView.scrollableTextView()
        scroll.frame = NSRect(x: 0, y: 0, width: 470, height: 240)
        guard let editor = scroll.documentView as? ClipTextView else { return }
        editor.copyText = { [weak editor, history] _ in
            guard let editor, let history else { return false }
            let selection = editor.attributedString().attributedSubstring(from: editor.selectedRange())
            return history.copyFromEditor(selection, rich: rich)
        }
        editor.isRichText = rich
        editor.allowsUndo = true
        editor.usesAdaptiveColorMappingForDarkAppearance = true
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.isAutomaticSpellingCorrectionEnabled = false
        editor.textContainerInset = NSSize(width: 8, height: 8)
        editor.font = .systemFont(ofSize: 15)
        let hasRTF = capture?.payload.items.joined().contains { $0.type == NSPasteboard.PasteboardType.rtf.rawValue }
        if let capture, rich, hasRTF == true {
            editor.textStorage?.setAttributedString(capture.attributedText)
        } else {
            editor.string = capture?.clip.text ?? ""
        }
        let original = NSAttributedString(attributedString: editor.attributedString())
        var target = id
        var message = rich ? "Changes are saved as RTF and plain text. Other formats will be removed." : ""
        while prompt(target == nil ? "New Text" : "Edit Text", message: message,
                     action: target == nil && id != nil ? "Save as New" : "Save", accessory: scroll, responder: editor) {
            let value = editor.attributedString()
            if target != nil && value.isEqual(to: original) { return }
            guard !value.string.isEmpty else { message = "Enter some text before saving."; continue }
            let output: Capture
            do { output = try Capture.editedText(value, rich: rich) }
            catch { message = error.localizedDescription; continue }
            history.notice = nil
            if let current = target {
                guard history.library.clips[current]?.fingerprint == capture?.clip.fingerprint else {
                    target = nil
                    message = "The original item changed or expired. You can save your edit as a new item."
                    continue
                }
                if history.replace(current, with: output) { return }
            } else if let new = history.add(output, to: history.project, manual: true) {
                history.filter = Filter()
                history.select(new)
                return
            }
            message = history.notice ?? "Could not save your changes. Try again."
        }
    }
}

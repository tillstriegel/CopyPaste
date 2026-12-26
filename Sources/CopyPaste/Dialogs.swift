import AppKit
import SwiftUI
import UniformTypeIdentifiers

extension AppController {
    private func withDialog(_ body: () -> Bool) -> Bool {
        closePreview()
        dialogOpen = true
        updateStack()
        defer {
            dialogOpen = false
            if panel.isVisible { panel.makeKeyAndOrderFront(nil) }
            updateStack()
        }
        return body()
    }

    @discardableResult
    func prompt(_ title: String, message: String = "", action: String,
                accessory: NSView? = nil, responder: NSView? = nil, destructive: Bool = false) -> Bool {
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
        return withDialog { alert.runModal() == .alertFirstButtonReturn }
    }

    private func projectURL(using chooser: NSSavePanel) -> URL? {
        guard let type = UTType(filenameExtension: ProjectFile.fileExtension, conformingTo: .data) else {
            history.notice = "Could not open the project file dialog."
            return nil
        }
        chooser.allowedContentTypes = [type]
        chooser.level = .popUpMenu
        return withDialog { chooser.runModal() == .OK } ? chooser.url : nil
    }

    func exportProject(_ id: UUID) {
        guard !history.transferringProject else { return }
        let chooser = NSSavePanel()
        chooser.title = "Export Project"
        chooser.prompt = "Export"
        chooser.nameFieldStringValue = "CopyPaste Project.\(ProjectFile.fileExtension)"
        chooser.message = "Keep this unencrypted file private. It includes all clipboard formats and file paths. Referenced files stay in place."
        guard let url = projectURL(using: chooser) else { return }
        history.transferringProject = true
        history.notice = "Exporting project…"
        Task {
            defer { history.transferringProject = false }
            do {
                try await ProjectFile.export(id, in: history.library, store: history.store, to: url)
                history.notice = "Project exported."
            } catch { history.notice = error.localizedDescription }
        }
    }

    func importProject() {
        guard !history.transferringProject else { return }
        let chooser = NSOpenPanel()
        chooser.title = "Import Project"
        chooser.message = "Choose a CopyPaste project file from a source you trust."
        guard let url = projectURL(using: chooser) else { return }
        Task { await importProject(from: url) }
    }

    func importProject(from url: URL) async {
        guard !history.transferringProject else { return }
        history.transferringProject = true
        defer { history.transferringProject = false }
        let presentation = history.presentation
        history.notice = "Reading project…"
        do {
            let file = try await ProjectFile.read(from: url)
            history.notice = nil
            guard panel.isVisible, history.presentation == presentation, history.draft == nil,
                  history.projectPicker == nil, !dialogOpen else { return }
            let count = file.captures.count
            let items = count == 1 ? "one item" : "\(count.formatted()) items"
            let name = file.availableName(in: history.library.projects)
            let label = name.count > 60 ? String(name.prefix(60)) + "…" : name
            let message = "Create a new project with \(items). Existing items stay unchanged. File paths still refer to the original locations."
            var failure: String?
            while prompt("Import “\(label)”?", message: failure ?? message, action: failure == nil ? "Import" : "Retry") {
                if history.importProject(file) { return }
                failure = history.notice ?? "Could not import the project."
            }
        } catch { history.notice = error.localizedDescription }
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
        colors.selectItem(at: Palette.index(original?.color ?? history.library.projects.count))
        let group = NSView(frame: NSRect(x: 0, y: 0, width: 290, height: 62))
        field.frame.origin.y = 36
        group.addSubview(field)
        group.addSubview(colors)
        var message = ""
        while prompt(original == nil ? "New Project" : "Edit Project", message: message,
                     action: original == nil ? "Create" : "Save", accessory: group, responder: field) {
            let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { message = "Enter a project name."; continue }
            guard ids.allSatisfy({ history.library.clips[$0] != nil }) else {
                history.notice = "A selected item expired or was deleted. Select the items again."
                return
            }
            if let original, !history.library.projects.contains(where: { $0.id == original.id }) {
                history.notice = "This project is no longer available."
                return
            }
            let project = original ?? Project(name: name, color: colors.indexOfSelectedItem)
            history.notice = nil
            let saved = history.change { library in
                if let i = library.projects.firstIndex(where: { $0.id == project.id }) {
                    library.projects[i].name = name
                    library.projects[i].color = colors.indexOfSelectedItem
                } else { library.projects.append(project) }
                library.addToProject(ids, to: project.id)
            }
            guard saved else { message = history.notice ?? "Could not save this project."; continue }
            if original == nil {
                if history.projectPicker != nil { closeProjects() }
                history.show(project.id)
            }
            return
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
        var message = ""
        while prompt("Rename Item", message: message, action: "Save", accessory: field, responder: field) {
            guard history.library.clips[id] != nil else {
                history.notice = "The item expired or was deleted."
                return
            }
            let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            history.notice = nil
            if history.change({ $0.clips[id]?.title = name }) { return }
            message = history.notice ?? "Could not rename this item."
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
            } else if history.saveNewText(output) { return }
            message = history.notice ?? "Could not save your changes. Try again."
        }
    }
}

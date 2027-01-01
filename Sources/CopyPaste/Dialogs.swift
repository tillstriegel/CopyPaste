import AppKit
import SwiftUI

extension AppController {
    func withDialog(_ window: NSWindow, keepingEdits: Bool = false,
                    _ body: () -> NSApplication.ModalResponse) -> NSApplication.ModalResponse {
        guard !dialogOpen, !history.sessionInactive else { return .abort }
        let presentation = history.presentation
        closePreview()
        dialogOpen = true
        if !keepingEdits { pendingDecision = window }
        updateStack()
        defer {
            pendingDecision = nil
            dialogOpen = false
            if panel.isVisible { panel.makeKeyAndOrderFront(nil) }
            updateStack()
        }
        let response = body()
        // A click can already be in the event queue when the display sleeps.
        guard !history.sessionInactive, keepingEdits || history.presentation == presentation else { return .abort }
        return response
    }

    func cancelPendingDecision() {
        guard let window = pendingDecision else { return }
        if let parent = window.sheetParent { parent.endSheet(window, returnCode: .cancel) }
        else if let chooser = window as? NSSavePanel { chooser.cancel(nil) }
        else if NSApp.modalWindow === window { NSApp.abortModal() }
    }

    @discardableResult
    func prompt(_ title: String, message: String = "", action: String,
                accessory: NSView? = nil, responder: NSView? = nil, destructive: Bool = false,
                keepingEdits: Bool = false) -> Bool {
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
        return withDialog(alert.window, keepingEdits: keepingEdits) { alert.runModal() } == .alertFirstButtonReturn
    }

    private func input(_ value: String, placeholder: String) -> NSTextField {
        let field = NSTextField(string: value)
        field.placeholderString = placeholder
        field.frame = NSRect(x: 0, y: 0, width: 290, height: 24)
        field.selectText(nil)
        return field
    }

    @objc func chooseCopyDates() {
        let dates = CopyDatesView(period: history.filter.period)
        let presentation = history.presentation
        var message = "Choose one day or include every day through the second date."
        while prompt("Filter by Copy Date", message: message, action: "Apply", accessory: dates, responder: dates.first) {
            guard panel.isVisible, history.presentation == presentation else { return }
            guard let period = dates.period else {
                message = "The second date must be on or after the first date."
                continue
            }
            history.filter.period = period
            return
        }
    }

    func editProject(_ original: Project? = nil, pin ids: [UUID] = [], from picker: ProjectPicker? = nil) {
        let initialName = picker?.query.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let selection = picker?.mode == .open ? [] : picker?.selection ?? ids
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
        let create = picker?.mode == .move ? "Create and Move" : "Create"
        while prompt(original == nil ? "New Project" : "Edit Project", message: message,
                     action: original == nil ? create : "Save", accessory: group, responder: field, keepingEdits: true) {
            let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { message = "Enter a project name."; continue }
            if picker?.moveIssue(in: history.library) != nil { return }
            guard selection.allSatisfy({ history.library.clips[$0] != nil }) else {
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
                if let picker { try picker.save(to: project.id, in: &library) }
                else { try library.addToProject(ids, to: project.id) }
            }
            guard saved else { message = history.notice ?? "Could not save this project."; continue }
            if original == nil {
                if history.projectPicker != nil { closeProjects() }
                history.show(project.id)
            }
            return
        }
    }

    func confirmEdit(_ warning: EditHistory.Warning) -> Bool {
        switch warning {
        case .discardDraft:
            return prompt("Discard the unfinished draft?",
                          message: "This change affects a project or item used by your draft. Undo can’t restore the draft.",
                          action: "Discard Draft and Continue", destructive: true)
        case .permanentDeletion(let count, let limit, let discardsDraft):
            var message = "\(limit.rawValue) Deleting the selection also clears earlier undo steps."
            if discardsDraft { message += " Your unfinished draft will be discarded." }
            return prompt("Permanently delete \(count == 1 ? "this item" : "\(count) items")?",
                          message: message, action: "Delete Permanently", destructive: true)
        }
    }

    func confirmRemoval(_ review: CleanupReview, canRemoveFromHistory: Bool) -> History.Removal? {
        guard canRemoveFromHistory else {
            let single = review.ids.count == 1
            let title = single ? "Delete this item from all projects?" : "Delete \(review.ids.count) items from all projects?"
            let message = single ? "This item is saved only in projects." : "These items are saved only in projects."
            return prompt(title, message: message, action: "Delete Everywhere", destructive: true) ? .everywhere : nil
        }
        let alert = NSAlert()
        alert.messageText = review.pinned.count == 1 ? "One selected item is pinned." :
            "\(review.pinned.count) selected items are pinned."
        alert.informativeText = "Remove from History keeps pinned items in their projects. Delete Everywhere also removes them from all projects."
        if review.deleteCount > 0 {
            let other = review.deleteCount == 1 ? "the unpinned item" : "\(review.deleteCount) unpinned items"
            alert.informativeText += " Both actions delete \(other)."
        }
        alert.addButton(withTitle: "Remove from History").hasDestructiveAction = review.deleteCount > 0
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Delete Everywhere").hasDestructiveAction = true
        alert.window.level = .popUpMenu
        let response = withDialog(alert.window) { alert.runModal() }
        switch response {
        case .alertFirstButtonReturn: return .history
        case .alertThirdButtonReturn: return .everywhere
        default: return nil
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
        while prompt("Rename Item", message: message, action: "Save", accessory: field, responder: field, keepingEdits: true) {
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
                     action: target == nil && id != nil ? "Save as New" : "Save", accessory: scroll, responder: editor,
                     keepingEdits: true) {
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
            } else if history.saveNewItem(output) { return }
            message = history.notice ?? "Your changes haven’t been saved."
        }
    }
}

private final class CopyDatesView: NSView {
    let first = NSDatePicker()
    private let last = NSDatePicker()
    private let through = NSButton(checkboxWithTitle: "Through", target: nil, action: nil)

    var period: CopyPeriod? {
        CopyPeriod.including(first.dateValue, through: last.isEnabled ? last.dateValue : first.dateValue)
    }

    init(period: CopyPeriod?) {
        super.init(frame: NSRect(x: 0, y: 0, width: 270, height: 66))
        let label = NSTextField(labelWithString: "Date")
        label.frame = NSRect(x: 18, y: 41, width: 72, height: 18)
        addSubview(label)
        through.frame = NSRect(x: 0, y: 6, width: 93, height: 20)
        through.target = self
        through.action = #selector(updateRange)
        addSubview(through)
        for (field, y, name) in [(first, 36, "Copy date"), (last, 0, "Through date")] {
            field.datePickerStyle = .textFieldAndStepper
            field.datePickerElements = .yearMonthDay
            field.frame = NSRect(x: 98, y: y, width: 172, height: 30)
            field.setAccessibilityLabel(name)
            addSubview(field)
        }
        first.dateValue = Date()
        if case .dates(let range) = period {
            first.dateValue = range.lowerBound
            last.dateValue = range.upperBound.addingTimeInterval(-1)
            if !Calendar.current.isDate(first.dateValue, inSameDayAs: last.dateValue) { through.state = .on }
        }
        first.target = self
        first.action = #selector(updateRange)
        updateRange()
    }

    required init?(coder: NSCoder) { nil }

    @objc private func updateRange() {
        last.isEnabled = through.state == .on
        if !last.isEnabled { last.dateValue = first.dateValue }
    }
}

import AppKit
import UniformTypeIdentifiers

extension AppController {
    private func projectLabel(_ name: String) -> String {
        name.count > 60 ? "\(name.prefix(42))…\(name.suffix(16))" : name
    }

    private func projectURL(using chooser: NSSavePanel) -> URL? {
        guard let type = UTType(filenameExtension: ProjectFile.fileExtension, conformingTo: .data) else {
            history.notice = "Could not open the project file dialog."
            return nil
        }
        chooser.allowedContentTypes = [type]
        chooser.level = .popUpMenu
        let response = withDialog(chooser) { chooser.runModal() }
        return response == .OK ? chooser.url : nil
    }

    func exportProject(_ id: UUID) {
        guard !history.transferringProject else { return }
        let chooser = NSSavePanel()
        chooser.title = "Export Project"
        chooser.prompt = "Export"
        chooser.nameFieldStringValue = "CopyPaste Project.\(ProjectFile.fileExtension)"
        chooser.message = "This file includes all clipboard formats and file paths. Referenced files stay in place. Anyone can read an unprotected file."
        let protect = NSButton(checkboxWithTitle: "Protect with a password", target: nil, action: nil)
        protect.state = .on
        protect.sizeToFit()
        chooser.accessoryView = protect
        guard let url = projectURL(using: chooser) else { return }
        let password: String?
        if protect.state == .on {
            guard let value = projectPassword(confirm: true) else { return }
            password = value
        } else { password = nil }
        history.transferringProject = true
        let progress = "Exporting project…"
        history.notice = progress
        Task {
            defer { history.transferringProject = false }
            do {
                try await ProjectFile.export(id, in: history.library, store: history.store, to: url, password: password)
                if history.notice == progress { history.showConfirmation("Project exported.") }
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

    func openProjectFiles(_ urls: [URL]) async {
        guard !dialogOpen, !history.transferringProject, history.spaceRecovery == nil,
              history.draft == nil, history.projectPicker == nil, preferences?.isVisible != true else {
            projectOpenError("Finish the current task in CopyPaste and open the file again.")
            return
        }
        guard urls.count == 1, let url = urls.first, ProjectFile.canReview(url) else {
            projectOpenError("Open one local .copypasteproject file at a time.")
            return
        }
        // An open request can come from another app. Ask before reading the
        // file or requesting a password, and keep the user's history hidden.
        let presentation = history.presentation
        let label = projectLabel(url.deletingPathExtension().lastPathComponent)
        guard prompt("Review “\(label)”?", message: "Only open CopyPaste projects from a source you trust. You can review the items before importing.",
                     action: "Review"), history.presentation == presentation else { return }
        await importProject(from: url, fromFinder: true)
    }

    private func projectOpenError(_ message: String) {
        if panel.isVisible || dialogOpen { history.notice = message; return }
        let alert = NSAlert()
        alert.messageText = "Project import"
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        alert.window.level = .popUpMenu
        _ = withDialog(alert.window) { alert.runModal() }
    }

    func importProject(from url: URL, fromFinder: Bool = false) async {
        let wasVisible = panel.isVisible
        guard !history.transferringProject, wasVisible || fromFinder else { return }
        history.transferringProject = true
        defer { history.transferringProject = false }
        let presentation = history.presentation
        func canContinue() -> Bool {
            panel.isVisible == wasVisible && history.presentation == presentation && history.draft == nil &&
                history.projectPicker == nil && !dialogOpen && preferences?.isVisible != true
        }
        var password: String?
        while canContinue() {
            let progress = password == nil ? "Reading project…" : "Unlocking project…"
            if wasVisible { history.notice = progress }
            defer { if history.notice == progress { history.notice = nil } }
            do {
                let file = try await ProjectFile.read(from: url, password: password)
                if canContinue(), confirmImport(file, canContinue: canContinue), !wasVisible {
                    presentShelf(in: history.project)
                }
                return
            } catch let error as AppError where error == ProjectProtection.passwordRequired || error == ProjectProtection.cannotUnlock {
                guard canContinue(), let value = projectPassword(confirm: false, message: error.message) else { return }
                password = value
            } catch {
                if canContinue() { projectOpenError(error.localizedDescription) }
                return
            }
        }
    }

    private func confirmImport(_ file: ProjectFile, canContinue: () -> Bool) -> Bool {
        let label = projectLabel(file.availableName(in: history.library.projects))
        let review = ProjectReview(file, name: label)
        let alert = review.alert
        defer { review.cancelSearch() }
        while canContinue() {
            let response = withDialog(alert.window) { alert.runModal() }
            guard canContinue(), let selected = review.selection else { return false }
            switch response {
            case .alertFirstButtonReturn:
                if history.importProject(selected) { return true }
                alert.informativeText = history.notice ?? "Could not import the project."
                alert.buttons.first?.title = "Retry"
            case .alertThirdButtonReturn:
                if history.copyWithoutSaving({ selected.captures }) {
                    if panel.isVisible { history.showConfirmation("Copied without importing.") }
                } else {
                    projectOpenError(history.notice ?? "Could not copy the selection.")
                }
                return false
            default:
                return false
            }
        }
        return false
    }

    func projectPassword(confirm: Bool, message: String = "") -> String? {
        let group = NSView(frame: NSRect(x: 0, y: 0, width: 290, height: confirm ? 62 : 26))
        func field(_ label: String, y: CGFloat) -> NSSecureTextField {
            let field = NSSecureTextField(frame: NSRect(x: 0, y: y, width: 290, height: 26))
            field.placeholderString = label
            field.setAccessibilityLabel(label)
            group.addSubview(field)
            return field
        }
        let password = field("Password", y: confirm ? 36 : 0)
        let verification = confirm ? field("Confirm password", y: 0) : nil
        let title = confirm ? "Protect project file" : "Unlock project file"
        var info = confirm ? "Use a long, unique password. CopyPaste cannot recover it." : message
        return history.withoutCapture {
            defer {
                password.stringValue = ""
                verification?.stringValue = ""
            }
            while prompt(title, message: info, action: confirm ? "Export" : "Unlock", accessory: group, responder: password) {
                let value = password.stringValue
                guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !value.contains("\0") else {
                    info = "Enter a password."
                    continue
                }
                if let verification, value != verification.stringValue {
                    info = "The passwords do not match. Enter them again."
                    password.stringValue = ""
                    verification.stringValue = ""
                    continue
                }
                return value
            }
            return nil
        }
    }
}

import AppKit
import UniformTypeIdentifiers

extension AppController {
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
        history.notice = "Exporting project…"
        Task {
            defer { history.transferringProject = false }
            do {
                try await ProjectFile.export(id, in: history.library, store: history.store, to: url, password: password)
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
        func canContinue() -> Bool {
            panel.isVisible && history.presentation == presentation && history.draft == nil &&
                history.projectPicker == nil && !dialogOpen
        }
        var password: String?
        while canContinue() {
            do {
                let file = try await ProjectFile.read(from: url, password: password)
                history.notice = nil
                if canContinue() { confirmImport(file) }
                return
            } catch let error as AppError where error == ProjectProtection.passwordRequired || error == ProjectProtection.cannotUnlock {
                history.notice = nil
                guard canContinue(), let value = projectPassword(confirm: false, message: error.message) else { return }
                password = value
                history.notice = "Unlocking project…"
            } catch { history.notice = error.localizedDescription; return }
        }
    }

    private func confirmImport(_ file: ProjectFile) {
        let count = file.captures.count
        let items = count == 1 ? "one item" : "\(count.formatted()) items"
        let name = file.availableName(in: history.library.projects)
        let label = name.count > 60 ? String(name.prefix(60)) + "…" : name
        let message = "Create a new project with \(items). The local library is unencrypted. File paths still refer to the original locations."
        var failure: String?
        while prompt("Import “\(label)”?", message: failure ?? message, action: failure == nil ? "Import" : "Retry") {
            if history.importProject(file) { return }
            failure = history.notice ?? "Could not import the project."
        }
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

import SwiftUI

extension Project {
    func opensFirst(in app: Source) -> Bool {
        guard let openingApps else { return false }
        return Source.isListed(app.bundleID, in: openingApps.lazy.map(\.bundleID))
    }
}

extension History {
    func canChooseProject(for app: Source) -> Bool {
        let id = app.bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        return !id.isEmpty && id == app.bundleID && id.caseInsensitiveCompare(Source.local.bundleID) != .orderedSame &&
            !Source.isListed(id, in: Capture.ignoredApps) && !Source.isListed(id, in: excluded)
    }

    func openingProject(for app: Source) -> UUID? {
        guard canChooseProject(for: app) else { return nil }
        return library.projects.first { !$0.members.isEmpty && $0.opensFirst(in: app) }?.id
    }

    func setOpeningProject(_ id: UUID?, for app: Source) {
        guard !sessionInactive else { return }
        let target = library.projects.firstIndex { $0.id == id }
        if id != nil {
            guard target != nil else { notice = "This project is no longer available."; return }
            guard canChooseProject(for: app) else { notice = "Choose an app that is not ignored."; return }
        }
        let previous = library.projects.firstIndex { $0.opensFirst(in: app) }
        guard previous != target else { return }
        // Move the setting in one edit so Undo can also restore the previous project.
        let saved = change { library in
            if let previous {
                let remaining = library.projects[previous].openingApps?.filter {
                    $0.bundleID.caseInsensitiveCompare(app.bundleID) != .orderedSame
                } ?? []
                library.projects[previous].openingApps = remaining.isEmpty ? nil : remaining
            }
            if let target {
                library.projects[target].openingApps = (library.projects[target].openingApps ?? []) + [app]
            }
        }
        guard saved else { return }
        if let target, library.projects[target].members.isEmpty {
            showConfirmation("Pin an item to open this project first in \(app.name).")
        } else {
            let name = target.map { library.projects[$0].name } ?? "History"
            showConfirmation("In \(app.name), the shelf will open to \(name).")
        }
    }
}

struct OpeningProjectMenu: View {
    let project: Project
    let current: Source
    let history: History

    private var apps: [Source] {
        var saved = project.openingApps ?? []
        if history.canChooseProject(for: current) {
            // Use the current name even after a language change or an app rename.
            saved.removeAll { $0.bundleID.caseInsensitiveCompare(current.bundleID) == .orderedSame }
            saved.append(current)
        }
        return saved
    }

    var body: some View {
        let choices = Source.options(apps)
        if !choices.isEmpty {
            Menu("Open First In") {
                ForEach(choices, id: \.source.bundleID) { app, title in
                    Toggle(title, isOn: Binding(
                        get: { project.opensFirst(in: app) },
                        set: { history.setOpeningProject($0 ? project.id : nil, for: app) }
                    ))
                }
            }
        }
    }
}

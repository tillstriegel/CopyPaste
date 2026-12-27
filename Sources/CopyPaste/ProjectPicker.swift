import SwiftUI

// Keep this search independent of the current shelf query and selection.
@MainActor
final class ProjectPicker: ObservableObject {
    enum Mode { case open, pin, move }

    @Published var query = "" {
        didSet { if query != oldValue { highlight = nil } }
    }
    @Published var highlight: UUID?
    @Published var mode: Mode {
        didSet { if mode != oldValue { error = nil } }
    }
    @Published var error: String?
    let source: UUID?
    let selection: [UUID]
    let selectedIDs: Set<UUID>

    init(mode: Mode, selection: [UUID], current: UUID?) {
        self.mode = mode
        source = current
        self.selection = selection
        selectedIDs = Set(selection)
        highlight = current
    }

    func matches(_ projects: [Project]) -> [Project] {
        let search = SearchQuery(query)
        if search.terms.isEmpty { return projects }
        return projects.filter { project in
            search.terms.allSatisfy { project.name.localizedStandardContains($0) }
        }
    }

    func destination(in projects: [Project]) -> Project? {
        let matches = matches(projects)
        return matches.first { $0.id == highlight } ?? matches.first
    }

    func move(_ step: Int, in projects: [Project]) {
        let matches = matches(projects)
        guard !matches.isEmpty else { return }
        let index = matches.firstIndex { $0.id == highlight } ?? 0
        highlight = matches[max(0, min(index + step, matches.count - 1))].id
    }

    func savedCount(in project: Project) -> Int {
        project.members.lazy.filter(selectedIDs.contains).count
    }

    func alreadySaved(in project: Project) -> Bool {
        !selection.isEmpty && savedCount(in: project) == selection.count
    }

    func canChoose(_ project: Project) -> Bool {
        switch mode {
        case .open: true
        case .pin: !alreadySaved(in: project)
        case .move: project.id != source
        }
    }

    func moveIssue(in library: Library) -> AppError? {
        mode == .move ? library.moveIssue(selectedIDs, from: source) : nil
    }

    func save(to project: UUID, in library: inout Library) throws {
        switch mode {
        case .open: break
        case .pin: try library.addToProject(selection, to: project)
        case .move: try library.moveToProject(selection, from: source, to: project)
        }
    }
}

extension AppController {
    func showProjects(_ mode: ProjectPicker.Mode, ids: [UUID]? = nil) {
        history.finishSearch()
        let selection = ids ?? history.selected
        guard mode == .open || !selection.isEmpty else { return }
        closePreview()
        panel.makeFirstResponder(nil)
        let picker = ProjectPicker(mode: mode, selection: selection, current: history.project)
        if mode != .open, history.project != nil {
            picker.highlight = history.library.projects.first(where: picker.canChoose)?.id
        }
        history.projectPicker = picker
    }

    func closeProjects() {
        panel.makeFirstResponder(nil)
        history.projectPicker = nil
    }

    func createFromPicker() {
        guard let picker = history.projectPicker, picker.moveIssue(in: history.library) == nil else { return }
        editProject(from: picker)
    }

    func chooseProject(_ project: Project? = nil, item: UUID? = nil) {
        guard let picker = history.projectPicker, picker.moveIssue(in: history.library) == nil else { return }
        guard let destination = project ?? picker.destination(in: history.library.projects) else {
            createFromPicker()
            return
        }
        if picker.mode == .open {
            closeProjects()
            if let item { history.reveal(item, in: destination.id) }
            else { history.show(destination.id) }
        } else {
            guard picker.canChoose(destination) else { return }
            guard history.change({ try picker.save(to: destination.id, in: &$0) }) else {
                picker.error = history.notice
                return
            }
            closeProjects()
            history.showConfirmation(picker.mode == .move ? "Moved to \(destination.name)." : "Pinned to \(destination.name).")
        }
    }
}

struct ProjectChooser: View {
    @ObservedObject var picker: ProjectPicker
    @ObservedObject var history: History
    let app: AppController

    var body: some View {
        let matches = picker.matches(history.library.projects)
        let current = matches.first { $0.id == picker.highlight } ?? matches.first
        let issue = picker.moveIssue(in: history.library)
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                SearchBox(text: $picker.query, app: app, projects: true)
                    .frame(minWidth: 140, maxWidth: 320).frame(height: 27)
                Picker("Project action", selection: $picker.mode) {
                    Text("Open").tag(ProjectPicker.Mode.open)
                    Text("Pin").tag(ProjectPicker.Mode.pin)
                    Text("Move").tag(ProjectPicker.Mode.move)
                }.labelsHidden().pickerStyle(.segmented).fixedSize().disabled(picker.selection.isEmpty)
                Spacer()
                Button("New Project…", systemImage: "plus") { app.createFromPicker() }
                    .disabled(issue != nil)
                    .fixedSize().help(history.bindings.title("Create a project", for: .newProject))
            }
            GeometryReader { area in
                HStack(spacing: 14) {
                    projects(matches, current: current)
                        .frame(width: max(215, min(440, area.size.width * 0.36)))
                    Group {
                        if let current { contents(current).id(current.id) }
                        else {
                            ContentUnavailableView(history.library.projects.isEmpty ? "No projects yet" : "No matching projects",
                                systemImage: "folder", description: Text("Use New Project to create one."))
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 12))
                }
            }
            HStack {
                if let error = issue?.message ?? picker.error {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true).help(error)
                } else if picker.mode == .move {
                    if let id = picker.source, let source = history.library.projects.first(where: { $0.id == id }) {
                        Text("Move from “\(source.name)”").lineLimit(1).help(source.name)
                    } else {
                        Text("Move out of History. Still searchable.").lineLimit(1)
                    }
                } else if picker.mode == .pin {
                    let saved = current.map(picker.savedCount) ?? 0
                    Text(saved > 0 ? "\(picker.selection.count) selected · \(saved) already pinned" :
                        "\(picker.selection.count) selected").foregroundStyle(.secondary)
                } else {
                    Text("\(matches.count) \(matches.count == 1 ? "project" : "projects")").foregroundStyle(.secondary)
                }
                Spacer()
                Button("Cancel") { app.closeProjects() }.help("Return to the shelf  Esc")
                Button(actionTitle(current)) { app.chooseProject() }.buttonStyle(.borderedProminent)
                    .disabled(issue != nil || current.map(picker.canChoose) == false)
            }
        }
        .padding(18)
        .onAppear {
            DispatchQueue.main.async {
                if history.projectPicker === picker { app.panel.makeFirstResponder(app.search) }
            }
        }
    }

    private func actionTitle(_ project: Project?) -> String {
        guard let project else { return "New Project…" }
        if picker.mode == .open { return "Open Project" }
        if picker.mode == .move {
            if project.id == picker.source { return "Current Project" }
            return picker.selection.count == 1 ? "Move 1 Item" : "Move \(picker.selection.count) Items"
        }
        let count = picker.selection.count - picker.savedCount(in: project)
        if count <= 0 { return "Already Pinned" }
        return count == 1 ? "Pin 1 Item" : "Pin \(count) Items"
    }

    private func projects(_ matches: [Project], current: Project?) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 3) {
                    ForEach(matches) { project in
                        let selected = project.id == current?.id
                        HStack(spacing: 9) {
                            Circle().fill(Palette.color(project.color)).frame(width: 10, height: 10)
                            MatchText(text: project.name, search: SearchQuery(picker.query), singleLine: true)
                                .lineLimit(1).fontWeight(.medium)
                            Spacer(minLength: 4)
                            if picker.mode != .open && picker.alreadySaved(in: project) {
                                Image(systemName: "checkmark").accessibilityLabel("Already pinned")
                            }
                            Text(project.members.count.formatted()).foregroundStyle(.secondary).monospacedDigit()
                        }
                        .padding(.horizontal, 12).frame(height: 38)
                        .background(selected ? Color.accentColor.opacity(0.23) : .clear, in: RoundedRectangle(cornerRadius: 9))
                        .contentShape(Rectangle())
                        .onTapGesture(count: 2) { app.chooseProject(project) }
                        .onTapGesture { picker.highlight = project.id }
                        .accessibilityElement(children: .combine)
                        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : [.isButton])
                        .accessibilityAction { app.chooseProject(project) }
                        .id(project.id)
                    }
                }.padding(.trailing, 9)
            }
            .onChange(of: current?.id, initial: true) { _, id in
                if let id { proxy.scrollTo(id) }
            }
        }
    }

    private func contents(_ project: Project) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "folder.fill").foregroundStyle(Palette.color(project.color)).accessibilityHidden(true)
                Text(project.name).font(.headline).lineLimit(1)
                Spacer()
                Text("\(project.members.count) \(project.members.count == 1 ? "item" : "items")")
                    .font(.callout).foregroundStyle(.secondary)
            }
            if project.members.isEmpty {
                ContentUnavailableView("This project is empty", systemImage: "pin")
            } else {
                ScrollView {
                    LazyVStack(spacing: 3) {
                        ForEach(project.members, id: \.self) { id in
                            if let clip = history.library.clips[id] {
                                let row = HStack {
                                    ClipSummary(clip: clip, history: history, search: SearchQuery(""))
                                    if picker.mode != .open && picker.selectedIDs.contains(id) {
                                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                                            .accessibilityLabel("Already pinned")
                                    }
                                }
                                .padding(.horizontal, 10).frame(height: 50)
                                .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 8))
                                .contentShape(Rectangle())
                                .accessibilityElement(children: .combine)
                                if picker.mode == .open {
                                    Button { app.chooseProject(project, item: id) } label: { row }
                                        .buttonStyle(.plain).help("Show in this project")
                                } else { row }
                            }
                        }
                    }
                }
            }
        }.padding(14)
    }
}

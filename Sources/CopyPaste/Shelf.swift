import SwiftUI
import AppKit

enum Palette {
    static let colors: [NSColor] = [.systemBlue, .systemOrange, .systemMint, .systemPink,
                                    .systemPurple, .systemTeal, .systemYellow, .systemGreen]
    static let names = ["Blue", "Orange", "Mint", "Pink", "Purple", "Teal", "Yellow", "Green"]
    static func color(_ index: Int) -> Color {
        Color(nsColor: colors[abs(index % colors.count)])
    }
}

struct Shelf: View {
    @ObservedObject var history: History
    let app: AppController

    var body: some View {
        Group {
            if let draft = history.draft {
                PasteEditor(draft: draft, app: app, notice: history.notice)
            } else if let picker = history.projectPicker {
                ProjectChooser(picker: picker, history: history, app: app)
            } else {
                browser
            }
        }
        .background(Glass())
        .clipShape(RoundedRectangle(cornerRadius: 23, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 23, style: .continuous)
            .strokeBorder(.white.opacity(0.22), lineWidth: 1).allowsHitTesting(false))
        .overlay(alignment: .top) {
            ShelfResizeHandle(defaults: history.defaults, layout: history.activeLayout).frame(width: 92, height: 14)
        }
    }

    private var browser: some View {
        VStack(spacing: 0) {
            toolbar.frame(height: 54).padding(.horizontal, 18)
            if history.results.isEmpty {
                empty.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if history.layout == .list {
                ClipList(history: history, app: app).padding(.horizontal, 16)
            } else {
                GeometryReader { area in
                    timeline(area: area.size)
                }
            }
            footer.frame(height: 36).padding(.horizontal, 21)
        }
    }

    private var toolbar: some View {
        HStack(spacing: 12) {
            SearchBox(text: $history.filter.query, app: app).frame(minWidth: 120, maxWidth: 196).frame(height: 27)
            filters
            Divider().frame(height: 18)
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    HStack(spacing: 5) {
                        tab("History", selected: history.project == nil, color: nil) { history.show(nil) }
                            .id("history")
                        ForEach(history.library.projects) { project in
                            projectTab(project).id(project.id.uuidString)
                        }
                    }
                    .frame(height: 34)
                }
                .scrollIndicators(.hidden)
                .onChange(of: history.project) { _, value in
                    proxy.scrollTo(value?.uuidString ?? "history")
                }
            }
            Button { app.showProjects(.open) } label: {
                Image(systemName: "folder").frame(width: 24, height: 26).contentShape(Rectangle())
            }.help("Find a project  ⌘P")
            Button { app.editProject() } label: {
                Image(systemName: "plus").frame(width: 26, height: 26).contentShape(Rectangle())
            }.help("New project  ⇧⌘N")
            Divider().frame(height: 18)
            if history.paused {
                Button(history.resumeAt.map { "Paused until \($0.formatted(date: .omitted, time: .shortened))" } ?? "Resume",
                       systemImage: "play.fill") { app.togglePause() }
                    .foregroundStyle(.orange)
                    .help("Resume saving new copies")
            }
            Button { app.showStack() } label: {
                Image(systemName: history.stack.state == .closed ? "square.stack.3d.up" : "square.stack.3d.up.fill")
                    .frame(width: 24, height: 26)
            }.help(history.stack.state == .closed ?
                   "Start a stack" + (history.bindings.active(.stack).map { "  " + $0.label } ?? "") : "Show stack")
            Picker("Shelf layout", selection: $history.layout) {
                ForEach(ShelfLayout.allCases, id: \.self) { layout in
                    Image(systemName: layout.symbol).accessibilityLabel(layout.rawValue)
                        .help(layout.rawValue).tag(layout)
                }
            }
            .labelsHidden().pickerStyle(.segmented).fixedSize().help("Cards, compact or list  ⌘L")
            options
            Button { app.dismiss() } label: {
                Image(systemName: "xmark.circle.fill").font(.system(size: 17))
                    .foregroundStyle(.secondary).frame(width: 22, height: 26)
            }.help("Close  Esc")
        }.buttonStyle(.plain).font(.system(size: 14, weight: .medium))
    }

    private func tab(_ name: String, selected: Bool, color: Color?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let color { Circle().fill(color).frame(width: 9, height: 9) }
                else { Image(systemName: "clock.arrow.circlepath").font(.body) }
                Text(name).lineLimit(1).frame(maxWidth: 200)
            }
            .fixedSize().padding(.horizontal, 12).frame(height: 29)
            .background(.primary.opacity(selected ? 0.13 : 0), in: Capsule())
            .contentShape(Capsule())
        }
    }

    private func projectTab(_ project: Project) -> some View {
        tab(project.name, selected: history.project == project.id, color: Palette.color(project.color)) {
            history.show(project.id)
        }
        .contextMenu {
            Button("Edit Project…") { app.editProject(project) }
            Button("Move Left") { moveProject(project, by: -1) }
                .disabled(project.id == history.library.projects.first?.id)
            Button("Move Right") { moveProject(project, by: 1) }
                .disabled(project.id == history.library.projects.last?.id)
            Divider()
            Button("Delete Project…", role: .destructive) { app.deleteProject(project) }
        }
        .onDrop(of: [ClipDrag.marker.rawValue], delegate: ProjectDrop(app: app, project: project.id, before: nil))
    }

    private func moveProject(_ project: Project, by delta: Int) {
        history.change { library in
            guard let i = library.projects.firstIndex(of: project),
                  library.projects.indices.contains(i + delta) else { return }
            library.projects.swapAt(i, i + delta)
        }
    }

    private func timeline(area: CGSize) -> some View {
        let size = history.layout.cardSize(in: area)
        return ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                LazyHStack(spacing: 15) {
                    ForEach(history.results) { clip in
                        ClipCard(clip: clip, history: history, app: app, size: size)
                            .id(clip.id)
                    }
                }
                .padding(.vertical, 7)
            }
            .contentMargins(.horizontal, 19, for: .scrollContent)
            .scrollIndicators(.hidden)
            .onAppear {
                if let id = history.cursor { proxy.scrollTo(id) }
            }
            .onChange(of: history.presentation) {
                if let first = history.results.first { proxy.scrollTo(first.id, anchor: .leading) }
            }
            .onChange(of: area) {
                if let id = history.cursor { proxy.scrollTo(id) }
            }
            .onChange(of: history.cursor) { _, id in
                if let id { proxy.scrollTo(id) }
            }
            .onChange(of: history.results.first?.id) { _, id in
                if let id, id == history.cursor { proxy.scrollTo(id, anchor: .leading) }
            }
        }
    }

    private var empty: some View {
        VStack(spacing: 8) {
            Image(systemName: history.filter != Filter() ? "magnifyingglass" :
                    (history.project == nil ? "doc.on.clipboard" : "pin"))
                .font(.system(size: history.layout == .compact ? 22 : 32, weight: .light))
                .foregroundStyle(.secondary)
            if history.filter != Filter() {
                Text("No matching items").font(.headline)
                Button("Clear search and filters") { history.filter = Filter() }.buttonStyle(.link)
            } else if history.paused {
                Text("History is paused").font(.headline)
                Button("Resume copying") { app.togglePause() }
            } else if history.project != nil {
                Text("This project is empty").font(.headline)
                Text("Drag a card here from History or create a note with ⌘N.").foregroundStyle(.secondary)
            } else {
                Text("Ready for your first copy").font(.headline)
                Text("Copy text, an image or a file with ⌘C. Your history stays on this Mac.")
                    .foregroundStyle(.secondary)
                if history.layout != .compact { Button("Create a text item…") { app.editText(nil) }.padding(.top, 4) }
            }
        }
    }

    private var filters: some View {
        Menu {
            Toggle("Pinned Only", isOn: $history.filter.pinnedOnly)
            Picker("Type", selection: $history.filter.kind) {
                Text("All types").tag(Kind?.none)
                ForEach(Kind.allCases, id: \.self) { kind in
                    Label(kind.rawValue, systemImage: kind.symbol).tag(Optional(kind))
                }
            }.pickerStyle(.menu)
            Picker("Application", selection: $history.filter.source) {
                Text("All apps").tag(String?.none)
                ForEach(Set(history.library.clips.values.map(\.source.name)).sorted(), id: \.self) { name in
                    Text(name).tag(Optional(name))
                }
            }.pickerStyle(.menu)
            Picker("Copied", selection: $history.filter.days) {
                Text("Any time").tag(Int?.none)
                Text("Last 24 hours").tag(Optional(1))
                Text("Last 7 days").tag(Optional(7))
                Text("Last 30 days").tag(Optional(30))
            }.pickerStyle(.menu)
            Divider()
            Button("Clear Filters") { history.filter = Filter() }
        } label: {
            Image(systemName: history.filter == Filter() ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                .font(.system(size: 17)).frame(width: 20)
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("Filter by pin, type, app or date")
    }

    private var options: some View {
        Menu {
            Button("New Text…   ⌘N") { app.editText(nil) }
            Button("New Project…   ⇧⌘N") { app.editProject() }
            Button("Find a Project…   ⌘P") { app.showProjects(.open) }
            Button("Pin to Project…   ⌘D") { app.showProjects(.pin) }.disabled(history.selection.isEmpty)
            Button("Undo   ⌘Z") { history.undo() }.disabled(!history.canUndo)
            Button("Redo   ⇧⌘Z") { history.redo() }.disabled(!history.canRedo)
            Divider()
            Button(history.paused ? "Resume History" : "Pause History   ⌘T") { app.togglePause() }
            if !history.paused {
                Menu("Pause For") {
                    ForEach(PauseDuration.allCases, id: \.self) { duration in
                        Button(duration.title) { history.pause(for: duration) }
                    }
                }
            }
            Toggle("Paste as Plain Text", isOn: $history.plainByDefault)
            Button("Settings…   ⌘,") { app.settings() }
            Divider()
            Button("Quit CopyPaste   ⌘Q") { app.quit() }
        } label: {
            Image(systemName: "ellipsis.circle").font(.system(size: 17)).frame(width: 22)
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("More options")
    }

    private var footer: some View {
        HStack(spacing: 12) {
            if let notice = history.notice {
                Text(notice)
                Button("Dismiss") { history.notice = nil }.buttonStyle(.link)
            } else if history.selection.count > 1 {
                Text("\(history.selection.count) selected")
                Button("Add to Stack") { app.enqueue(history.selected) }.buttonStyle(.link)
            } else if history.filter != Filter() {
                Text("\(history.results.count) \(history.results.count == 1 ? "match" : "matches")")
                if history.filter.pinnedOnly { Label("Pinned", systemImage: "pin.fill") }
                if let kind = history.filter.kind { Text(kind.rawValue) }
                if let source = history.filter.source { Text(source) }
                if let days = history.filter.days { Text(days == 1 ? "Last 24 hours" : "Last \(days) days") }
                Button("Clear") { history.filter = Filter() }.buttonStyle(.link)
            } else if let warning = history.shortcutWarning {
                Label(warning, systemImage: "exclamationmark.triangle")
                Button("Change Shortcut…") { app.showSettings(.shortcuts) }.buttonStyle(.link)
            } else if history.paused {
                Label("History paused", systemImage: "pause.circle.fill")
            } else {
                Label("\(history.results.count) \(history.results.count == 1 ? "item" : "items")", systemImage: "internaldrive")
                if !history.results.isEmpty {
                    Text(history.layout == .list ? "↑ ↓  Navigate     ⌘L  Cards     ⇧↩  Plain text" :
                            "← →  Navigate     Space  Preview     ⌘L  List     ⇧↩  Plain text")
                }
            }
            Spacer()
            if history.canUndoDelete {
                Button("Undo Delete   ⌘Z") { history.undo() }.buttonStyle(.link)
            }
            if !history.selection.isEmpty && history.selection.allSatisfy({ history.library.clips[$0]?.canUsePasteSpecial == true }) {
                Button("Paste Special…  ⌥↩") { app.showPasteSpecial(history.selected) }
                    .buttonStyle(.link).help("Edit or combine text for one paste")
            }
            if !DirectPaste.enabled {
                Button("Enable Direct Paste…") { DirectPaste.request() }.buttonStyle(.link)
                Text("↩  Copy, then ⌘V")
            } else if !history.results.isEmpty {
                Text("↩  Paste")
            }
        }
        .lineLimit(1).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
    }
}

struct SearchBox: NSViewRepresentable {
    @Binding var text: String
    let app: AppController
    var projects = false

    func makeNSView(context: Context) -> NSSearchField {
        let field = NSSearchField()
        field.placeholderString = projects ? "Find a project" : "Search  ⌘F"
        field.toolTip = projects ? "Search by project name." : "Search words in any order, or put a phrase in quotes."
        field.delegate = context.coordinator
        field.sendsSearchStringImmediately = true
        field.maximumRecents = 0
        app.search = field
        return field
    }

    func updateNSView(_ view: NSSearchField, context: Context) {
        if view.stringValue != text && (view.currentEditor() as? NSTextView)?.hasMarkedText() != true {
            view.stringValue = text
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator($text) }

    @MainActor
    final class Coordinator: NSObject, NSSearchFieldDelegate {
        let text: Binding<String>
        init(_ text: Binding<String>) { self.text = text }
        func controlTextDidChange(_ notification: Notification) {
            if let field = notification.object as? NSSearchField,
               (field.currentEditor() as? NSTextView)?.hasMarkedText() != true {
                text.wrappedValue = field.stringValue
            }
        }
    }
}

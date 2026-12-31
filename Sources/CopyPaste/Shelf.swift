import SwiftUI
import AppKit
import Combine

enum Palette {
    static let colors: [NSColor] = [.systemBlue, .systemOrange, .systemMint, .systemPink,
                                    .systemPurple, .systemTeal, .systemYellow, .systemGreen]
    static let names = ["Blue", "Orange", "Mint", "Pink", "Purple", "Teal", "Yellow", "Green"]
    static func index(_ value: Int) -> Int { abs(value % colors.count) }
    static func color(_ value: Int) -> Color { Color(nsColor: colors[index(value)]) }
}

struct Shelf: View {
    @ObservedObject var history: History
    let app: AppController

    var body: some View {
        Group {
            if let draft = history.draft {
                PasteEditor(draft: draft, app: app, notice: history.notice, direct: history.directPasteEnabled)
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
            if history.isSearching {
                ProgressView().controlSize(.small).accessibilityLabel("Searching")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if history.results.isEmpty {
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
            SearchBox(text: $history.filter.query, app: app)
                .frame(minWidth: 120, maxWidth: history.filter.query.utf8.count > 16 ? 340 : 196).frame(height: 27)
            filters
            Divider().frame(height: 18)
            GeometryReader { area in projectTabs(width: area.size.width) }
                .frame(minWidth: 96).frame(height: 34)
            Button { app.showProjects(.open) } label: {
                Image(systemName: "folder").frame(width: 24, height: 26).contentShape(Rectangle())
            }
            .accessibilityLabel("Find a project")
            .help(history.bindings.title("Find a project", for: .findProject))
            Button { app.editProject() } label: {
                Image(systemName: "plus").frame(width: 26, height: 26).contentShape(Rectangle())
            }
            .accessibilityLabel("New project")
            .help(history.bindings.title("New project", for: .newProject))
            Divider().frame(height: 18)
            if history.paused {
                let pause = history.resumeAt.map { "Paused until \($0.formatted(date: .omitted, time: .shortened))" }
                Button { app.togglePause() } label: {
                    ViewThatFits(in: .horizontal) {
                        Label(pause ?? "Resume", systemImage: "play.fill").fixedSize()
                        Image(systemName: "play.fill").frame(width: 20, height: 26)
                    }
                }
                .foregroundStyle(.orange)
                .accessibilityLabel("Resume history")
                .help(pause.map { "\($0). Resume saving new copies" } ?? "Resume saving new copies")
            }
            Button { app.showStack() } label: {
                HStack(spacing: 3) {
                    Image(systemName: history.stack.state == .closed ? "square.stack.3d.up" : "square.stack.3d.up.fill")
                        .frame(width: 24, height: 26)
                    if !history.stack.entries.isEmpty {
                        Text(history.stack.entries.count.formatted()).monospacedDigit().fixedSize()
                    }
                }
            }
            .accessibilityLabel(history.stack.state == .closed ? "Start stack" : "Show stack")
            .accessibilityValue(history.stack.entries.count.formatted())
            .help(history.stack.state == .closed ? history.bindings.title("Start a stack", for: .stack) : "Show stack")
            Picker("Shelf layout", selection: $history.layout) {
                ForEach(ShelfLayout.allCases, id: \.self) { layout in
                    Image(systemName: layout.symbol).accessibilityLabel(layout.rawValue)
                        .help(layout.rawValue).tag(layout)
                }
            }
            .labelsHidden().pickerStyle(.segmented).fixedSize()
            .help(history.bindings.title("Cards, compact or list", for: .toggleList))
            options
            Button { app.dismiss() } label: {
                Image(systemName: "xmark.circle.fill").font(.system(size: 17))
                    .foregroundStyle(.secondary).frame(width: 22, height: 26)
            }.accessibilityLabel("Close shelf").help("Close  Esc")
        }.buttonStyle(.plain).font(.system(size: 14, weight: .medium))
    }

    private func projectTabs(width: CGFloat) -> some View {
        HStack(spacing: 5) {
            tab("History", selected: history.project == nil, color: nil,
                iconOnly: width < 220 && !history.library.projects.isEmpty) { history.show(nil) }
            GeometryReader { area in
                // Narrower tabs have new positions. Drop the lazy stack's old width estimates.
                scrollingProjects(width: area.size.width).id(area.size.width)
            }
        }
    }

    private func scrollingProjects(width: CGFloat) -> some View {
        func showSelection(_ proxy: ScrollViewProxy) {
            if let id = history.project ?? history.library.projects.first?.id { proxy.scrollTo(id) }
        }
        // Leave room for the color dot, spacing and padding on a narrow display.
        let labelWidth = min(200, max(20, width - 40))
        return ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                LazyHStack(spacing: 5) {
                    ForEach(history.library.projects) { project in
                        projectTab(project, labelWidth: labelWidth)
                    }
                }
                .frame(height: 34)
            }
            .scrollIndicators(.hidden)
            .onChange(of: history.project, initial: true) { showSelection(proxy) }
            .onChange(of: history.library.projects) { before, after in
                // Pinning into a different tab should not move the drop target.
                if !before.elementsEqual(after, by: { $0.id == $1.id && $0.name == $1.name }) {
                    showSelection(proxy)
                }
            }
        }
    }

    private func tab(_ name: String, selected: Bool, color: Color?, labelWidth: CGFloat = 200, iconOnly: Bool = false,
                     action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let color { Circle().fill(color).frame(width: 9, height: 9) }
                else { Image(systemName: "clock.arrow.circlepath").font(.body) }
                if !iconOnly { Text(name).lineLimit(1).frame(maxWidth: labelWidth) }
            }
            .fixedSize().padding(.horizontal, iconOnly ? 8 : 12).frame(height: 29)
            .background(.primary.opacity(selected ? 0.13 : 0), in: Capsule())
            .contentShape(Capsule())
        }
        .accessibilityLabel(name)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(color == nil ? "History  ⇧⌘←" : name)
    }

    private func projectTab(_ project: Project, labelWidth: CGFloat) -> some View {
        tab(project.name, selected: history.project == project.id, color: Palette.color(project.color), labelWidth: labelWidth) {
            history.show(project.id)
        }
        .contextMenu {
            Button("Edit Project…") { app.editProject(project) }
            OpeningProjectMenu(project: project, current: app.shelfApp, history: history)
            Button("Export Project…") { app.exportProject(project.id) }.disabled(history.transferringProject)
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
                HistoryCards(results: history.results, history: history, app: app, size: size)
                    .modifier(ScrollToSelection(history: history, panel: app.panel, proxy: proxy))
                    .padding(.vertical, 7)
            }
            .contentMargins(.horizontal, 19, for: .scrollContent)
            .scrollIndicators(.hidden)
            .onChange(of: history.results.first?.id) { _, id in
                if let id, id == history.cursor { proxy.scrollTo(id, anchor: .leading) }
            }
        }
        .id(history.project)
    }

    private var empty: some View {
        VStack(spacing: 8) {
            Image(systemName: history.filter != Filter() ? "magnifyingglass" :
                    (history.project == nil ? "doc.on.clipboard" : "pin"))
                .font(.system(size: history.layout == .compact ? 22 : 32, weight: .light))
                .foregroundStyle(.secondary)
            if history.filter != Filter() {
                Text("No matching items").font(.headline)
                if history.layout != .compact {
                    Text("Try fewer words, or search by app:Mail, type:link, project:Work or is:pinned.")
                        .foregroundStyle(.secondary).multilineTextAlignment(.center).padding(.horizontal)
                }
                Button("Clear search and filters") { history.filter = Filter() }.buttonStyle(.link)
            } else if history.paused {
                Text("History is paused").font(.headline)
                Button("Resume copying") { app.togglePause() }
            } else if history.project != nil {
                Text("This project is empty").font(.headline)
                Text("Drag a card here from History.").foregroundStyle(.secondary)
                Button(history.bindings.title("New Text…", for: .newText)) { app.editText(nil) }.buttonStyle(.link)
            } else {
                if history.clipboardAccessDenied {
                    Text("Clipboard access is off").font(.headline)
                    Text("Allow CopyPaste in System Settings → Privacy & Security → Paste from Other Apps.")
                        .foregroundStyle(.secondary).multilineTextAlignment(.center).padding(.horizontal)
                } else {
                    Text(history.library.clips.isEmpty ? "Ready for your first copy" : "History is empty").font(.headline)
                    let reopen = history.shelfShortcut.map { "press \($0.label)" } ?? "click the clipboard in the menu bar"
                    Text("Press Esc, copy something with ⌘C, then \(reopen).")
                        .foregroundStyle(.secondary).multilineTextAlignment(.center).padding(.horizontal)
                    if history.layout != .compact {
                        Text("Your history stays on this Mac.").foregroundStyle(.secondary)
                    }
                }
                if history.layout != .compact { Button("Create a text item…") { app.editText(nil) }.padding(.top, 4) }
            }
        }
    }

    private var filters: some View {
        Button { app.showFilters() } label: {
            Image(systemName: history.filter.hasFilters ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                .font(.system(size: 17)).frame(width: 20, height: 26).contentShape(Rectangle())
        }
        .accessibilityLabel("Filter by pin, template, type, app or date")
        .help("Filter by pin, template, type, app or date  ⌘F in Search")
    }

    private func filterButton(_ title: String, remove: @escaping () -> Void) -> some View {
        Button(action: remove) {
            HStack(spacing: 4) {
                Text(title)
                Image(systemName: "xmark.circle.fill")
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Remove filter \(title)")
        .help("Remove filter \(title)")
    }

    private var activeFilters: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                if history.filter.pinnedOnly { filterButton("Pinned") { history.filter.pinnedOnly = false } }
                if history.filter.templatesOnly { filterButton("Templates") { history.filter.templatesOnly = false } }
                if let kind = history.filter.kind { filterButton(kind.rawValue) { history.filter.kind = nil } }
                if let source = history.filter.source { filterButton(source.name) { history.filter.source = nil } }
                if let period = history.filter.period { filterButton(period.title) { history.filter.period = nil } }
            }.fixedSize()
            Button("Filters…") { app.showFilters() }.buttonStyle(.link)
        }
    }

    private var options: some View {
        Menu {
            if #available(macOS 14.4, *) {
                Button(history.bindings.title("Item Actions…", for: .itemActions)) { app.showItemActions() }
                    .disabled(history.selection.isEmpty)
                Divider()
            }
            Button(history.bindings.title("New Text…", for: .newText)) { app.editText(nil) }
            Button(history.bindings.title("New Project…", for: .newProject)) { app.editProject() }
            Button(history.bindings.title("Find a Project…", for: .findProject)) { app.showProjects(.open) }
            Button(history.bindings.title("Pin to Project…", for: .pin)) { app.showProjects(.pin) }
                .disabled(history.selection.isEmpty)
            Button(history.bindings.title("Move to Project…", for: .moveToProject)) { app.showProjects(.move) }
                .disabled(history.selection.isEmpty)
            Button("Import Project…") { app.importProject() }.disabled(history.transferringProject)
            if let id = history.project {
                Button("Export Project…") { app.exportProject(id) }.disabled(history.transferringProject)
            }
            Divider()
            Button("Undo   ⌘Z") { history.undo() }.disabled(!history.canUndo)
            Button("Redo   ⇧⌘Z") { history.redo() }.disabled(!history.canRedo)
            Divider()
            Button(history.bindings.title(history.paused ? "Resume History" : "Pause History", for: .pauseOnShelf)) {
                app.togglePause()
            }
            if !history.paused {
                Menu("Pause For") {
                    ForEach(PauseDuration.allCases, id: \.self) { duration in
                        Button(duration.title) { history.pause(for: duration) }
                    }
                }
            }
            Toggle("Copy Only Mode", isOn: $history.copyOnlyMode)
            Toggle("Plain Text by Default", isOn: $history.plainByDefault)
            if history.canSetDefaults(for: app.shelfApp) {
                AppFormatMenu(title: "Text Format in \(app.shelfApp.name)", destination: app.shelfApp, history: history)
            }
            if !history.copyOnlyMode && !history.accessibilityAllowed {
                Button("Enable Direct Paste…") { DirectPaste.request() }
            }
            Button("Settings…   ⌘,") { app.settings() }
            Divider()
            Button("Quit CopyPaste   ⌘Q") { app.quit() }
        } label: {
            Image(systemName: "ellipsis.circle").font(.system(size: 17)).frame(width: 22)
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .accessibilityLabel("More options").help("More options")
    }

    private var footer: some View {
        let direct = history.directPasteEnabled
        return ViewThatFits(in: .horizontal) {
            footer(direct: direct, compact: false, showKeys: true)
            footer(direct: direct, compact: false)
            footer(direct: direct, compact: true)
        }
        .lineLimit(1).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
    }

    private func footer(direct: Bool, compact: Bool, showKeys: Bool = false) -> some View {
        HStack(spacing: 12) {
            if let notice = history.notice {
                Text(notice).lineLimit(compact ? 2 : 1).help(notice)
                if case .pasteOrder = history.pendingSave {
                    Button("Save Order") { history.retrySave() }.buttonStyle(.link).fixedSize()
                        .help("Save the original paste time without pasting again.")
                } else if history.unsavedCopy != nil {
                    Button("Retry Save") { history.retrySave() }.buttonStyle(.link).fixedSize()
                        .help("Save the last copy to History if it is still on the clipboard.")
                }
                Button("Dismiss") { history.notice = nil }.buttonStyle(.link).fixedSize()
            } else if history.selection.count > 1 {
                Text("\(history.selection.count) selected")
                Button("Add to Stack") { app.enqueue(history.selected) }.buttonStyle(.link)
            } else if history.filter != Filter() {
                if history.isSearching { Text("Searching…") }
                else { Text("\(history.results.count) \(history.results.count == 1 ? "match" : "matches")") }
                if history.filter.hasFilters { activeFilters }
                Button("Clear") { history.filter = Filter() }.buttonStyle(.link)
                if showKeys && !history.selection.isEmpty {
                    Button("Add to Stack and Search Again   ⌘↩") {
                        app.enqueue(history.selected, keepSearching: true)
                    }.buttonStyle(.link).fixedSize()
                }
            } else if history.clipboardAccessDenied && !history.results.isEmpty && !history.paused {
                Label("Clipboard access is off", systemImage: "lock")
                Button("Privacy Settings…") { app.showSettings(.privacy) }.buttonStyle(.link).fixedSize()
            } else if let warning = history.shortcutWarning {
                Label(warning, systemImage: "exclamationmark.triangle").help(warning)
                Button("Change Shortcut…") { app.showSettings(.shortcuts) }.buttonStyle(.link).fixedSize()
            } else if history.paused {
                Label("History paused", systemImage: "pause.circle.fill")
            } else {
                Label("\(history.results.count) \(history.results.count == 1 ? "item" : "items")", systemImage: "internaldrive")
                if showKeys && !history.results.isEmpty && history.heldDraft == nil {
                    let list = history.layout == .list
                    let shortcut = history.bindings.active(.toggleList).map { $0.label + (list ? "  Cards     " : "  List     ") } ?? ""
                    let format = app.shelfFormat == .plain ? "Plain text by default" : "⇧↩  Plain text"
                    Text((list ? "↑ ↓  Navigate     " : "← →  Navigate     Space  Preview     ") + shortcut + format)
                }
            }
            Spacer(minLength: 0)
            if let held = history.heldDraft, !compact || history.pendingSave == nil {
                Button { app.resumeDraft() } label: {
                    Label(compact ? "Resume Draft" : "Resume Draft  ⌥⇧↩", systemImage: "square.and.pencil")
                        .foregroundStyle(.primary).fontWeight(.semibold)
                }
                .buttonStyle(.link).fixedSize()
                .accessibilityLabel("Resume draft")
                .help("Continue editing until \(held.expires.formatted(date: .omitted, time: .shortened))  ⌥⇧↩")
                Button("Discard") { history.heldDraft = nil }.buttonStyle(.link).fixedSize()
                    .accessibilityLabel("Discard unfinished draft").help("Discard unfinished draft")
                Divider().frame(height: 14)
            }
            if history.canUndoDelete && (!compact || history.pendingSave == nil) {
                Button(compact ? "Undo Delete" : "Undo Delete   ⌘Z") { history.undo() }.buttonStyle(.link).fixedSize()
            }
            if history.canUsePasteSpecial && (!compact || (history.notice == nil && history.heldDraft == nil)) {
                if history.canFillFields {
                    Button(compact ? "Fill In Fields…" : history.bindings.fillFieldsTitle) {
                        app.showPasteSpecial(history.selected, fillFields: true)
                    }
                    .buttonStyle(.link).fixedSize().help("Fill in a copy of the message. Keep the saved text for next time.")
                }
                if !compact || !history.canFillFields {
                    Button(compact ? "Paste Special…" : "Paste Special…  ⌥↩") { app.showPasteSpecial(history.selected) }
                        .buttonStyle(.link).fixedSize().help("Edit or combine text for one paste  ⌥↩")
                }
            }
            if !direct && !history.copyOnlyMode && (!compact || history.results.isEmpty) {
                Button("Enable Direct Paste…") { DirectPaste.request() }.buttonStyle(.link).fixedSize()
            }
            if !history.results.isEmpty {
                Text(direct ? "↩  Paste" : "↩  Copy, then ⌘V").fixedSize()
            }
        }
    }
}

// Only visible cards need to observe selection changes. Keeping the array
// separate lets SwiftUI reuse the collection after a jump through a long history.
private struct HistoryCards: View {
    let results: [Clip]
    let history: History
    let app: AppController
    let size: CGSize

    var body: some View {
        LazyHStack(spacing: 15) {
            ForEach(results) { clip in
                ClipCard(clip: clip, history: history, app: app, size: size)
                    .id(clip.id)
            }
        }
    }
}

struct SearchBox: NSViewRepresentable {
    @Binding var text: String
    let app: AppController
    var projects = false

    func makeNSView(context: Context) -> NSSearchField {
        let field = NSSearchField()
        field.placeholderString = projects ? "Find a project" : "Search  ⌘F"
        field.cell?.setAccessibilityLabel(projects ? "Search projects" : "Search clipboard history")
        field.toolTip = projects ? "Search by project name." :
            "Search words in any order or put a phrase in quotes. Narrow results with app:Mail, type:link, project:Work or is:pinned."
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

struct ScrollToSelection: ViewModifier {
    @ObservedObject var history: History
    let panel: ShelfPanel
    let proxy: ScrollViewProxy
    @State private var resizeCount = 0

    func body(content: Content) -> some View {
        // The lazy stack can keep stale accessibility frames after a resize.
        // Refresh it once the drag stops, so live resizing keeps its place.
        let resized = NotificationCenter.default.publisher(for: NSWindow.didResizeNotification, object: panel)
            .debounce(for: .milliseconds(65), scheduler: RunLoop.main)
        return content
            .id(resizeCount)
            .onChange(of: history.scrollTarget, initial: true) { _, target in
                if let target { proxy.scrollTo(target.id) }
            }
            .onChange(of: history.presentation) {
                if let first = history.results.first {
                    proxy.scrollTo(first.id, anchor: history.layout == .list ? .top : .leading)
                }
            }
            .onReceive(resized) { _ in resizeCount += 1 }
            .onChange(of: resizeCount) {
                if let id = history.cursor { proxy.scrollTo(id, anchor: .center) }
            }
    }
}

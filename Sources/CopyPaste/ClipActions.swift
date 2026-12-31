import AppKit
import SwiftUI

struct ClipActions: ViewModifier {
    let clip: Clip
    @ObservedObject var history: History
    let app: AppController

    private var selected: Bool { history.selection.contains(clip.id) }
    private var singleItem: Bool { !selected || history.selection.count == 1 }
    private var ids: [UUID] { selected ? history.selected : [clip.id] }

    func body(content: Content) -> some View {
        content
            // Leave the pin button on the trailing edge to handle its own events.
            .overlay(FirstClickRegion().padding(.trailing, 40))
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { app.paste(ids, format: NSEvent.modifierFlags.contains(.shift) ? .plain : .automatic) }
            .onTapGesture {
                app.panel.makeFirstResponder(nil)
                let flags = NSEvent.modifierFlags
                history.select(clip.id, extend: flags.contains(.shift), toggle: flags.contains(.command))
            }
            .simultaneousGesture(DragGesture(minimumDistance: 5).onChanged { _ in
                app.drag.begin(ids, history: history, panel: app.panel)
            })
            .onDrop(of: [ClipDrag.marker.rawValue], delegate: ProjectDrop(app: app, project: history.project, before: clip.id))
            .contextMenu { actions }
            // Combining the pin menu with a card presents the whole card as an
            // unnamed menu button. Expose one selectable item with its own actions.
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(clip.label), \(clip.source.name), \(clip.text.isEmpty ? clip.detail : String(clip.text.prefix(120)))")
            .accessibilityAddTraits(selected ? [.isSelected, .isButton] : [.isButton])
            .accessibilityAction { app.paste(ids) }
            .accessibilityAction(named: "Select") { history.select(clip.id) }
            .accessibilityAction(named: "Preview") { app.showPreview(clip.id) }
            .accessibilityAction(named: "Copy") { app.paste(ids, copyOnly: true) }
            .accessibilityAction(named: "Pin to project") { app.showProjects(.pin, ids: ids) }
            .accessibilityAction(named: "Add to stack") { app.enqueue(ids) }
            .accessibilityAction(named: "Add to stack and search again") { app.enqueue(ids, keepSearching: true) }
    }

    @ViewBuilder fileprivate var actions: some View {
        let verb = history.copyOnlyMode ? "Copy" : "Paste"
        let hasText = singleItem ? clip.canPasteText : history.selection.contains { history.library.clips[$0]?.canPasteText == true }
        let plain = hasText && app.shelfFormat == .plain
        Button(plain ? "\(verb) as Plain Text   ↩" : "\(verb)   ↩") { app.paste(ids) }
        if hasText && !plain {
            Button("\(verb) as Plain Text   ⇧↩") { app.paste(ids, format: .plain) }
        } else if plain && !history.copyOnlyMode {
            Button("Paste with Formatting") { app.paste(ids, format: .original) }
        }
        if history.library.clips[clip.id]?.canUsePasteSpecial == true {
            Button("Paste Special…   ⌥↩") { app.showPasteSpecial(ids) }
                .disabled(selected && !history.canUsePasteSpecial)
            if singleItem && clip.hasFieldMarkers {
                Button(history.bindings.fillFieldsTitle) { app.showPasteSpecial(ids, fillFields: true) }
            }
        }
        Button(history.copyOnlyMode ? "Copy Original   ⌘C" : "Copy   ⌘C") { app.paste(ids, copyOnly: true) }
        if !singleItem {
            Button("Preview Selection   Space") { app.showPreview(clip.id) }
            if history.selection.count == 2 && history.selection.allSatisfy({ history.library.clips[$0]?.canPasteText == true }) {
                Button("Compare Text") { app.showPreview(clip.id, selectionMode: .compare) }
            }
        }
        if singleItem {
            if let link = clip.cleanLink {
                Button("Copy Clean Link") { app.paste(ids, copyOnly: true, asText: link) }
            }
            if let color = clip.color {
                Button("Copy as RGB") { app.paste(ids, copyOnly: true, asText: color.rgb) }
            }
            if clip.supportsTextExtraction && !clip.recognizedText.isEmpty {
                Button(clip.kind == .pdf ? "Copy PDF Text" : "Copy Image Text") {
                    app.paste(ids, copyOnly: true, asText: clip.recognizedText)
                }
            }
        }
        Divider()
        Menu("Projects") { ProjectItems(clip: clip, history: history, app: app) }
        Button(history.bindings.title("Add to Stack", for: .stack)) { app.enqueue(ids) }
        Button("Add to Stack and Search Again   ⌘↩") { app.enqueue(ids, keepSearching: true) }
        if singleItem && clip.canPasteText { SplitMenu(clip: clip, app: app) }
        if singleItem {
            Divider()
            Menu(clip.source.name) {
                Button("Show Copies from This App") {
                    app.closePreview()
                    history.show(nil)
                    history.filter.source = clip.source
                }
                if !clip.source.bundleID.isEmpty && clip.source.bundleID != Source.local.bundleID {
                    if Source.isListed(clip.source.bundleID, in: history.excluded) {
                        Button("Manage Ignored Apps…") { app.showSettings(.privacy) }
                    } else {
                        Button("Ignore Future Copies…") { app.ignoreSource(clip.source) }
                    }
                }
            }
            if history.filter != Filter() || history.project != nil || history.library.projects.contains(where: { $0.members.contains(clip.id) }) {
                Menu("Show In") {
                    if clip.inHistory { Button("History") { history.reveal(clip.id, in: nil) } }
                    ForEach(history.library.projects.filter { $0.members.contains(clip.id) }) { project in
                        Button(project.name) { history.reveal(clip.id, in: project.id) }
                    }
                }
            }
            Button("Preview") { app.showPreview(clip.id) }
            Button("Show Details") { app.showPreview(clip.id, details: true) }
            Button(history.bindings.title("Rename…", for: .rename)) { app.rename(clip.id) }
            if clip.canPasteText { Button(history.bindings.title("Edit…", for: .edit)) { app.editText(clip.id) } }
            if clip.kind == .link { Button(history.bindings.title("Open Link", for: .open)) { app.open(clip.id) } }
            if clip.kind == .file { Button(history.bindings.title("Show in Finder", for: .open)) { app.open(clip.id) } }
            if clip.kind == .image {
                Button(history.bindings.title("Edit Image…", for: .edit)) { app.editItem(clip.id) }
                    .disabled(history.rotating != nil)
                Button("Rotate Left") { app.rotate(clip.id, .left) }.disabled(history.rotating != nil)
                Button("Rotate Right") { app.rotate(clip.id, .right) }.disabled(history.rotating != nil)
            }
            if clip.supportsTextExtraction { Button("Extract Text") { app.recognize(clip.id) } }
        }
        Divider()
        Button(history.project == nil ? "Delete" : "Remove from Project", role: .destructive) {
            app.remove(ids)
        }
    }
}

// A click on a card or list row should select it even when the preview has focus.
// Let SwiftUI handle all other events, including scrolling and context menus.
private struct FirstClickRegion: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { Region() }
    func updateNSView(_ view: NSView, context: Context) {}

    final class Region: NSView {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func hitTest(_ point: NSPoint) -> NSView? {
            guard window?.isKeyWindow == false, let event = NSApp.currentEvent,
                  event.type == .leftMouseDown, !event.modifierFlags.contains(.control) else { return nil }
            return super.hitTest(point)
        }
    }
}

@available(macOS 14.4, *)
extension AppController {
    func itemActionsMenu() -> NSMenu? {
        guard history.draft == nil, history.projectPicker == nil,
              let id = history.cursor, history.selection.contains(id),
              let clip = history.library.clips[id] else { return nil }
        let item = ClipActions(clip: clip, history: history, app: self)
        return NSHostingMenu(rootView: item.actions)
    }

    func showItemActions() {
        guard panel.isVisible, !dialogOpen else { return }
        history.finishSearch()
        guard let view = (preview ?? panel).contentView, let menu = itemActionsMenu() else { return }
        let origin = NSPoint(x: view.bounds.midX, y: view.bounds.midY)
        menu.popUp(positioning: nil, at: origin, in: view)
    }
}

struct PinMenu: View {
    let clip: Clip
    @ObservedObject var history: History
    let app: AppController

    var body: some View {
        Menu {
            ProjectItems(clip: clip, history: history, app: app)
        } label: {
            let pinned = history.library.projects.contains { $0.members.contains(clip.id) }
            Image(systemName: pinned ? "pin.fill" : "pin").frame(width: 18, height: 24)
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("Add to project")
    }
}

struct QuickPasteBadge: View {
    let clip: Clip
    @ObservedObject var history: History

    var body: some View {
        if let index = history.results.prefix(9).firstIndex(where: { $0.id == clip.id }) {
            Text("⌘\(index + 1)").monospacedDigit().font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary).padding(.horizontal, 5).padding(.vertical, 2)
                .background(.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 5))
        }
    }
}

private struct ProjectItems: View {
    let clip: Clip
    @ObservedObject var history: History
    let app: AppController

    private var ids: [UUID] { history.selection.contains(clip.id) ? history.selected : [clip.id] }

    var body: some View {
        let selectedIDs = ids
        let selection = Set(selectedIDs)
        Button(history.bindings.title("Find a Project…", for: .pin)) { app.showProjects(.pin, ids: selectedIDs) }
        Button(history.bindings.title("Move to Project…", for: .moveToProject)) { app.showProjects(.move, ids: selectedIDs) }
        Divider()
        ForEach(history.library.projects) { project in
            let allPinned = selection.count <= project.members.count && selection.isSubset(of: project.members)
            Button {
                history.change {
                    if allPinned { $0.unpin(selection, from: project.id) }
                    else { try $0.addToProject(selectedIDs, to: project.id) }
                }
            } label: {
                Label(project.name, systemImage: allPinned ? "checkmark" : "circle")
            }
        }
        Divider()
        Button("New Project…") { app.editProject(pin: ids) }
    }
}

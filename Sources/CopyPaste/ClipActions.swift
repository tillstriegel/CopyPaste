import AppKit
import SwiftUI

struct ClipActions: ViewModifier {
    let clip: Clip
    @ObservedObject var history: History
    let app: AppController

    private var selected: Bool { history.selection.contains(clip.id) }
    private var ids: [UUID] { selected ? history.selected : [clip.id] }

    func body(content: Content) -> some View {
        content
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { app.paste(ids, plain: NSEvent.modifierFlags.contains(.shift)) }
            .onTapGesture {
                app.panel.makeFirstResponder(nil)
                let flags = NSEvent.modifierFlags
                history.select(clip.id, extend: flags.contains(.shift), toggle: flags.contains(.command))
            }
            .onDrag { dragProvider() }
            .onDrop(of: [DragTypes.clips], delegate: ProjectDrop(history: history, project: history.project, before: clip.id))
            .contextMenu { actions }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(clip.label), \(clip.source.name), \(String(clip.text.prefix(120)))")
            .accessibilityAddTraits(selected ? [.isSelected, .isButton] : [.isButton])
            .accessibilityAction { app.paste(ids) }
    }

    @ViewBuilder private var actions: some View {
        Button("Paste") { app.paste(ids) }
        Button("Paste as Plain Text") { app.paste(ids, plain: true) }
        if history.library.clips[clip.id]?.canUsePasteSpecial == true {
            Button("Paste Special…   ⌥↩") { app.showPasteSpecial(ids) }
                .disabled(ids.contains { history.library.clips[$0]?.canUsePasteSpecial != true })
        }
        Button("Copy") { app.paste(ids, copyOnly: true) }
        if ids.count == 1 {
            if let link = clip.cleanLink {
                Button("Copy Clean Link") { app.paste(ids, copyOnly: true, asText: link) }
            }
            if let color = clip.color {
                Button("Copy as RGB") { app.paste(ids, copyOnly: true, asText: color.rgb) }
            }
            if clip.kind == .image && !clip.recognizedText.isEmpty {
                Button("Copy Image Text") { app.paste(ids, copyOnly: true, asText: clip.recognizedText) }
            }
        }
        Divider()
        Menu("Projects") { ProjectItems(clip: clip, history: history, app: app) }
        Button("Add to Stack") { app.enqueue(ids) }
        if ids.count == 1 {
            Divider()
            Menu(clip.source.name) {
                Button("Show Copies from This App") {
                    app.closePreview()
                    history.show(nil)
                    history.filter.source = clip.source.name
                }
                if !clip.source.bundleID.isEmpty && clip.source.bundleID != Source.local.bundleID {
                    if history.excluded.contains(clip.source.bundleID) {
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
            Button("Rename…") { app.rename(clip.id) }
            if clip.canPasteText { Button("Edit…") { app.editText(clip.id) } }
            if clip.kind == .link { Button("Open Link") { app.open(clip.id) } }
            if clip.kind == .file { Button("Show in Finder") { app.open(clip.id) } }
            if clip.kind == .image {
                Button("Rotate Right") { app.rotate(clip.id) }
                Button("Extract Text") { app.recognize(clip.id) }
            }
        }
        Divider()
        Button(history.project == nil ? "Delete Everywhere" : "Remove from Project", role: .destructive) {
            app.remove(ids)
        }
    }

    private func dragProvider() -> NSItemProvider {
        let provider = NSItemProvider()
        let moving = ids
        provider.registerDataRepresentation(forTypeIdentifier: DragTypes.clips, visibility: .ownProcess) { complete in
            complete(try? JSONEncoder().encode(moving), nil)
            return nil
        }
        if let captures = try? moving.map(history.capture),
           let items = try? Payload.output(captures, plain: false), let first = items.first {
            for type in first.types {
                guard let data = first.data(forType: type) else { continue }
                provider.registerDataRepresentation(forTypeIdentifier: type.rawValue, visibility: .all) { complete in
                    complete(data, nil)
                    return nil
                }
            }
        }
        return provider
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
        ForEach(history.library.projects) { project in
            let allPinned = selectedIDs.allSatisfy(project.members.contains)
            Button {
                history.change {
                    if allPinned { $0.unpin(Set(selectedIDs), from: project.id) }
                    else { $0.pin(selectedIDs, to: project.id) }
                }
            } label: {
                Label(project.name, systemImage: allPinned ? "checkmark" : "circle")
            }
        }
        Divider()
        Button("New Project…") { app.editProject(pin: ids) }
    }
}

enum DragTypes {
    static let clips = "local.till.copypaste.clips"
}

struct ProjectDrop: DropDelegate {
    let history: History
    let project: UUID?
    let before: UUID?

    func validateDrop(info: DropInfo) -> Bool { project != nil && info.hasItemsConforming(to: [DragTypes.clips]) }

    func performDrop(info: DropInfo) -> Bool {
        guard let project, let provider = info.itemProviders(for: [DragTypes.clips]).first else { return false }
        provider.loadDataRepresentation(forTypeIdentifier: DragTypes.clips) { data, _ in
            guard let data, let ids = try? JSONDecoder().decode([UUID].self, from: data) else { return }
            DispatchQueue.main.async {
                history.change { $0.pin(ids, to: project, before: before) }
            }
        }
        return true
    }
}

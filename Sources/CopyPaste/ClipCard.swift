import AppKit
import SwiftUI

struct ClipCard: View {
    let clip: Clip
    @ObservedObject var history: History
    let app: AppController
    @State private var hovered = false

    private var selected: Bool { history.selection.contains(clip.id) }
    private var compact: Bool { history.compact }
    private var ids: [UUID] { selected ? history.selected : [clip.id] }
    private var tint: Color {
        switch clip.kind {
        case .text: return Color(red: 0.18, green: 0.40, blue: 0.79)
        case .rich: return Color(red: 0.52, green: 0.32, blue: 0.77)
        case .link: return Color(red: 0.01, green: 0.51, blue: 0.52)
        case .image: return Color(red: 0.76, green: 0.25, blue: 0.44)
        case .pdf: return .red
        case .file: return Color(red: 0.74, green: 0.39, blue: 0.10)
        case .color: return .indigo
        case .other: return .gray
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).clipped()
            if !compact { metadata }
        }
        .frame(width: compact ? 203 : 244, height: compact ? 118 : 228)
        .background(Color(nsColor: .textBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .shadow(color: .black.opacity(0.14), radius: 4, y: 2)
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(selected ? Color.accentColor : Color.primary.opacity(hovered ? 0.18 : 0), lineWidth: 3)
                .padding(-5)
                .allowsHitTesting(false)
        }
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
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

    private var header: some View {
        HStack(spacing: 8) {
            if let icon = AppIcons.shared.icon(clip.source.bundleID) {
                Image(nsImage: icon).resizable().frame(width: compact ? 22 : 32, height: compact ? 22 : 32)
            } else {
                Image(systemName: clip.kind.symbol).font(.system(size: 18))
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(clip.label).font(.system(size: compact ? 13 : 15, weight: .semibold)).lineLimit(1)
                if !compact {
                    TimelineView(.periodic(from: .now, by: 60)) { _ in
                        Text(clip.date.formatted(.relative(presentation: .named, unitsStyle: .abbreviated)))
                            .font(.system(size: 11)).opacity(0.9).lineLimit(1)
                    }
                }
            }
            Spacer(minLength: 0)
            Menu {
                projects
            } label: {
                let pinned = history.library.projects.contains { $0.members.contains(clip.id) }
                Image(systemName: pinned ? "pin.fill" : "pin").frame(width: 18, height: 24)
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("Add to project")
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 12).frame(height: compact ? 36 : 54)
        .background(tint.gradient)
        .help("\(clip.source.name) • \(clip.date.formatted())")
    }

    @ViewBuilder private var content: some View {
        if clip.kind == .image, let thumbnail = history.thumbnail(clip.id) {
            Image(nsImage: thumbnail).resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if clip.kind == .color, let raw = Int(clip.text.dropFirst(), radix: 16) {
            Color(red: Double(raw >> 16) / 255, green: Double((raw >> 8) & 255) / 255, blue: Double(raw & 255) / 255)
        } else if [.file, .pdf, .other].contains(clip.kind) {
            VStack(spacing: 7) {
                Image(systemName: clip.kind.symbol).font(.system(size: compact ? 20 : 39)).foregroundStyle(tint)
                Text(clip.text.isEmpty ? clip.kind.rawValue : clip.text)
                    .lineLimit(2).truncationMode(.middle).multilineTextAlignment(.center)
            }.padding(8).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(alignment: .leading, spacing: 7) {
                if clip.kind == .link && !compact {
                    Label(clip.detail, systemImage: "globe").foregroundStyle(tint)
                        .font(.system(size: 15, weight: .semibold)).lineLimit(1)
                }
                Text(verbatim: String(clip.text.prefix(800)))
                    .font(.system(size: compact ? 13 : (clip.text.utf8.count < 45 ? 21 : 14),
                                  weight: .regular, design: .default))
                    .lineSpacing(2).lineLimit(compact ? 3 : 7)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }.padding(compact ? 10 : 14)
        }
    }

    private var metadata: some View {
        HStack(spacing: 5) {
            ForEach(history.library.projects.filter { $0.members.contains(clip.id) }.prefix(3)) { project in
                Circle().fill(Palette.color(project.color)).frame(width: 8, height: 8).help(project.name)
            }
            Text(clip.detail).lineLimit(1)
            Spacer()
            if let index = history.results.prefix(9).firstIndex(where: { $0.id == clip.id }) {
                Text("⌘\(index + 1)").monospacedDigit().padding(.horizontal, 5).padding(.vertical, 2)
                    .background(.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 5))
            }
        }.font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
            .padding(.horizontal, 12).frame(height: 31)
    }

    @ViewBuilder private var projects: some View {
        ForEach(history.library.projects) { project in
            let allPinned = ids.allSatisfy(project.members.contains)
            Button {
                let selectedIDs = ids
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

    @ViewBuilder private var actions: some View {
        Button("Paste") { app.paste(ids) }
        Button("Paste as Plain Text") { app.paste(ids, plain: true) }
        Button("Copy") { app.paste(ids, copyOnly: true) }
        Divider()
        Menu("Projects") { projects }
        Button("Add to Stack") { app.enqueue(ids) }
        if ids.count == 1 {
            Divider()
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

@MainActor
final class AppIcons {
    static let shared = AppIcons()
    private let cache = NSCache<NSString, NSImage>()

    func icon(_ bundle: String) -> NSImage? {
        if let icon = cache.object(forKey: bundle as NSString) { return icon }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) else { return nil }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        cache.setObject(icon, forKey: bundle as NSString)
        return icon
    }
}

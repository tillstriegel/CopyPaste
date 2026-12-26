import AppKit
import SwiftUI
import PDFKit

extension AppController {
    func showPreview(_ id: UUID, file: URL? = nil, details: Bool = false,
                     selectionMode: SelectionPreview.Mode = .text) {
        guard panel.isVisible, let clip = history.library.clips[id] else { return }
        if let file {
            guard clip.kind == .file, file.isLocalFileReference,
                  (try? history.store.payload(for: clip).fileURLs.contains(file)) == true else {
                history.notice = "This file is not available for Quick Look."
                return
            }
        }
        if details || file != nil || !history.selection.contains(id) { history.select(id) }
        guard history.selection.contains(id) else { return }
        closePreview(restoreFocus: false)
        let window = ShelfPanel()
        panel.previewWindow = window
        positionShelf()
        window.contentView = NSHostingView(rootView: ClipPreview(history: history, app: self, inspectedFile: file,
                                                               showingDetails: details, selectionMode: selectionMode))
        window.orderFrontRegardless()
    }

    func closePreview(restoreFocus: Bool = true) {
        guard let preview else { return }
        preview.orderOut(nil)
        preview.contentView = nil
        panel.previewWindow = nil
        if restoreFocus {
            positionShelf()
            panel.makeKeyAndOrderFront(nil)
        }
    }

    func rotate(_ id: UUID, _ direction: ImageRotation) {
        Task { await history.rotate(id, direction) }
    }

    func recognize(_ id: UUID) {
        Task { await history.recognize(id, extract: true) }
    }
}

struct ClipPreview: View {
    @ObservedObject var history: History
    let app: AppController
    var embedded = false
    @State var inspectedFile: URL?
    @State var showingDetails = false
    var selectionMode: SelectionPreview.Mode = .text

    var body: some View {
        let clip = history.cursor.flatMap { history.library.clips[$0] }
        let multiple = !embedded && history.selection.count > 1
        let title = multiple ? "\(history.selection.count) items" : clip?.label
        VStack(spacing: 10) {
            if multiple {
                SelectionPreview(history: history, app: app, mode: selectionMode)
            } else if let clip {
                let id = clip.id
                HStack {
                    Label(clip.label, systemImage: clip.kind.symbol).font(.headline).lineLimit(1)
                    Spacer()
                    if history.selection.count == 1 {
                        if clip.canPasteText { Button("Edit…") { app.editText(id) } }
                        if clip.kind == .link { Button("Open Link") { app.open(id) } }
                        if clip.kind == .file { Button("Show in Finder") { app.open(id) } }
                        if clip.kind == .image {
                            if history.rotating == id {
                                ProgressView().controlSize(.small).accessibilityLabel("Rotating image")
                            } else {
                                Button("Edit Image", systemImage: "crop") { app.editItem(id) }
                                    .labelStyle(.iconOnly).help("Crop or cover part of the image").disabled(history.rotating != nil)
                                Button("Rotate Left", systemImage: "rotate.left") { app.rotate(id, .left) }
                                    .labelStyle(.iconOnly).help("Rotate left").disabled(history.rotating != nil)
                                Button("Rotate Right", systemImage: "rotate.right") { app.rotate(id, .right) }
                                    .labelStyle(.iconOnly).help("Rotate right").disabled(history.rotating != nil)
                            }
                        }
                        if clip.supportsTextExtraction { Button("Extract Text") { app.recognize(id) } }
                    } else {
                        Button("Preview \(history.selection.count) Items") { app.showPreview(id) }
                            .help("Preview the selection in paste order  Space")
                    }
                    Button(history.directPasteEnabled ? "Paste" : "Copy") {
                        app.paste(history.selected, format: app.shelfFormat, copyOnly: !history.directPasteEnabled)
                    }
                    if !embedded {
                        Button { app.closePreview() } label: { Image(systemName: "xmark.circle") }
                            .buttonStyle(.plain).accessibilityLabel("Close preview").help("Close preview  Esc")
                    }
                }
                Group {
                    if showingDetails && history.selection.count == 1 {
                        ClipDetails(clip: clip, history: history).id(clip.fingerprint).id(id)
                    } else if let file = inspectedFile, clip.kind == .file {
                        FileInspection(url: file) { inspectedFile = nil }
                    } else if let color = clip.color {
                        VStack(spacing: 12) {
                            color.swatch
                            HStack {
                                MatchText(text: clip.text, search: history.filter.search)
                                Text(color.rgb).foregroundStyle(.secondary)
                                Spacer()
                                if history.selection.count == 1 {
                                    Button("Copy as RGB") { app.paste([id], copyOnly: true, asText: color.rgb) }
                                }
                            }.padding([.horizontal, .bottom], 12)
                        }
                    } else {
                        PreviewContent(clip: clip, history: history, app: app, search: history.filter.search)
                            .id(clip.fingerprint)
                            .id(clip.id)
                    }
                }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                HStack {
                    if !showingDetails || history.selection.count != 1 {
                        Text(clip.source.name)
                        Text(clip.date.formatted())
                    }
                    Spacer()
                    Text(clip.detail)
                    if history.selection.count == 1 {
                        Button {
                            showingDetails.toggle()
                        } label: {
                            Label(showingDetails ? "Preview" : "Details",
                                  systemImage: showingDetails ? "eye" : "info.circle")
                                .font(.callout).frame(minHeight: 20).contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless).fixedSize()
                    }
                }.font(.caption).foregroundStyle(.secondary).lineLimit(1)
            } else if history.isSearching {
                ProgressView().accessibilityLabel("Searching")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(embedded ? 12 : 16)
        .background {
            if embedded { Color.primary.opacity(0.055) } else { Glass() }
        }
        .clipShape(RoundedRectangle(cornerRadius: embedded ? 14 : 18))
        .onChange(of: history.cursor) { inspectedFile = nil }
        .onChange(of: history.isSearching ? "Searching…" : title, initial: true) { _, title in
            guard !embedded else { return }
            if let title { app.preview?.title = title }
            else { app.closePreview() }
        }
    }
}

private struct PreviewContent: View {
    let clip: Clip
    let history: History
    let app: AppController
    let search: SearchQuery

    private enum Content {
        case loading, unavailable
        case text(NSAttributedString), link(LinkParts), files([URL]), media(MediaPreview.Media)
    }
    @State private var content = Content.loading

    var body: some View {
        Group {
            switch content {
            case .loading: ProgressView().controlSize(.small)
            case .unavailable: Text("Preview unavailable").foregroundStyle(.secondary)
            case .text(let text):
                SearchableText(text: text, search: search, rich: clip.kind == .rich, copyText: copyText)
            case .link(let link):
                LinkPreview(address: clip.text, link: link, search: search, copyText: copyText) {
                    app.paste([clip.id], copyOnly: true, asText: $0)
                }
            case .media(let media):
                MediaPreview(media: media, text: clip.recognizedText, search: search, copyText: copyText) {
                    app.paste([clip.id], copyOnly: true, asText: clip.recognizedText)
                }
            case .files(let urls):
                FilePreview(urls: urls, search: search, copyText: copyText,
                            copyPaths: { app.paste([clip.id], copyOnly: true, asText: $0) },
                            inspect: { app.showPreview(clip.id, file: $0) })
            }
        }.task {
            let loaded = await load()
            if !Task.isCancelled { content = loaded }
        }
    }

    private func copyText(_ selection: String) -> Bool {
        history.write([clip.id], plain: true, copyOnly: true, asText: selection) != nil
    }

    // Load native formats once per preview. Plain text is already in memory.
    private func load() async -> Content {
        let reader = history.reader
        do {
            switch clip.kind {
            case .link:
                if let link = LinkParts(clip) { return .link(link) }
                return .text(.preview(clip.text))
            case .image:
                if let image = await history.imagePreview.preview(for: clip) { return .media(.image(image)) }
            case .pdf:
                if let data = try await reader.payload(for: clip).pdfData, !Task.isCancelled,
                   let document = PDFDocument(data: data),
                   !document.isLocked { return .media(.pdf(document)) }
            case .file:
                let urls = try await reader.fileURLs(for: clip)
                return urls.isEmpty ? .unavailable : .files(urls)
            case .rich:
                let copy = try await reader.capture(for: clip)
                guard !Task.isCancelled, copy.clip.canPasteText else { return .unavailable }
                if copy.payload.items.joined().contains(where: { $0.type == NSPasteboard.PasteboardType.rtf.rawValue }) {
                    return .text(copy.attributedText)
                }
                return .text(.preview(copy.clip.text))
            default:
                return .text(.preview(clip.text))
            }
        } catch { return .unavailable }
        return .unavailable
    }
}

extension NSAttributedString {
    static func preview(_ text: String) -> NSAttributedString {
        NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 16), .foregroundColor: NSColor.textColor])
    }
}

struct SearchableText: View {
    let text: NSAttributedString
    let search: SearchQuery
    let rich: Bool
    let copyText: (String) -> Bool
    @State private var matches = PreviewMatches()
    @State private var part: Int?
    @State private var showAll = false

    var body: some View {
        let parts = PreviewParts(text.string as NSString)
        let split = !showAll && parts.ranges.count > 1
        let matchPart = parts.index(of: matches.current)
        let index = min(part ?? matchPart, parts.ranges.count - 1)
        let visible: NSRange? = split ? parts.range(at: index, showing: matches.current) : nil
        let away = split && matches.current != nil && index != matchPart
        let navigate: ((Bool) -> Void)? = matches.canNavigate || away ? { move($0) } : nil
        VStack(spacing: 0) {
            if split || matches.canNavigate {
                navigation(index: index, count: split ? parts.ranges.count : 1, away: away)
                Divider()
            }
            TextPreview(text: text, label: "Text preview", rich: rich, copyText: copyText,
                        ranges: matches.ranges, current: matches.current, move: navigate, part: visible)
        }
        .onChange(of: search.terms, initial: true) { _, terms in
            part = nil
            matches = terms.isEmpty ? PreviewMatches() : PreviewMatches(search, in: text.string)
        }
    }

    private func navigation(index: Int, count: Int, away: Bool) -> some View {
        HStack(spacing: 8) {
            if count > 1 {
                Button { part = index - 1 } label: { Image(systemName: "chevron.left") }
                    .disabled(index == 0).accessibilityLabel("Previous part")
                Text("Part \(index + 1) of \(count)").monospacedDigit()
                    .help("Long lines appear in parts. ⌘A selects the full text.")
                Button { part = index + 1 } label: { Image(systemName: "chevron.right") }
                    .disabled(index + 1 == count).accessibilityLabel("Next part")
                if text.length <= 256 * 1_024 {
                    Button("Show All") { showAll = true }
                        .help("Load the whole text in one view. Long lines can take time.")
                } else {
                    Text("⌘A selects all").foregroundStyle(.secondary)
                }
            }
            Spacer()
            if away {
                Button("Show Match") { part = nil }
            }
            if matches.canNavigate {
                if !away { Text(matches.position).monospacedDigit().foregroundStyle(.secondary) }
                Button { move(true) } label: { Image(systemName: "chevron.up") }
                    .help("Previous match  ⌥↑").accessibilityLabel("Previous match")
                Button { move(false) } label: { Image(systemName: "chevron.down") }
                    .help("Next match  ⌥↓").accessibilityLabel("Next match")
            }
        }
        .controlSize(.small).lineLimit(1).padding(.horizontal, 10).frame(height: 32)
    }

    private func move(_ backwards: Bool) {
        part = nil
        matches.move(backwards: backwards)
    }
}

struct TextPreview: NSViewRepresentable {
    let text: NSAttributedString
    let label: String
    let rich: Bool
    let copyText: (String) -> Bool
    let ranges: [NSRange]
    let current: NSRange?
    let move: ((Bool) -> Void)?
    var part: NSRange? = nil

    final class Coordinator {
        var ranges: [NSRange]?
        var current: NSRange?
        var part: NSRange?
    }
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = ClipTextView.scrollableTextView()
        scroll.drawsBackground = false
        if let view = scroll.documentView as? ClipTextView {
            view.copyText = copyText
            view.isEditable = false
            view.setAccessibilityLabel(label)
            // Jump to a distant match without laying out every preceding paragraph.
            view.layoutManager?.allowsNonContiguousLayout = true
            view.drawsBackground = false
            // RTF often specifies black text. Adapt the preview without rewriting the payload.
            view.usesAdaptiveColorMappingForDarkAppearance = rich
            view.textContainerInset = NSSize(width: 10, height: 12)
        }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let last = context.coordinator
        guard let view = scroll.documentView as? ClipTextView, let layout = view.layoutManager else { return }
        view.moveMatch = move
        let replace = last.ranges == nil || last.part != part
        guard replace || last.ranges != ranges || last.current != current else { return }
        if replace {
            last.part = part
            view.setSelectedRange(NSRange(location: 0, length: 0))
            view.copyAllParts = part == nil ? nil : { copyText(text.string) }
            view.textStorage?.setAttributedString(part.map(text.attributedSubstring(from:)) ?? text)
        }
        last.ranges = ranges
        last.current = current
        func local(_ range: NSRange) -> NSRange? {
            guard let part else { return range }
            let overlap = NSIntersectionRange(range, part)
            guard overlap.length > 0 else { return nil }
            return NSRange(location: overlap.location - part.location, length: overlap.length)
        }
        let current = current.flatMap(local)
        let full = NSRange(location: 0, length: part?.length ?? text.length)
        layout.removeTemporaryAttribute(.backgroundColor, forCharacterRange: full)
        layout.removeTemporaryAttribute(.foregroundColor, forCharacterRange: full)
        for range in ranges.compactMap(local) where range.length > 0 {
            layout.addTemporaryAttributes([.backgroundColor: NSColor.systemYellow, .foregroundColor: NSColor.black],
                                          forCharacterRange: range)
        }
        if let current, current.length > 0, move != nil {
            layout.addTemporaryAttributes([.backgroundColor: NSColor.systemOrange, .foregroundColor: NSColor.black],
                                          forCharacterRange: current)
        }
        if let current, full.length > 0, current.length == 0 || current.length > 1_024 {
            // An insertion has no highlight on one side. Follow its location
            // when the pane wraps, without laying out a whole changed passage.
            let anchor = min(current.location, full.length - 1)
            view.revealWhenVisible((view.string as NSString).rangeOfComposedCharacterSequence(at: anchor))
        } else {
            view.revealWhenVisible(current ?? NSRange(location: 0, length: 0))
        }
    }
}

import AppKit
import SwiftUI

extension AppController {
    func showStackPanel() {
        guard canShowStack, let display = ShelfPanel.display() else {
            stackPanel?.orderOut(nil)
            return
        }
        if stackPanel == nil {
            let window = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                 backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.level = .floating
            window.hidesOnDeactivate = false
            window.isMovableByWindowBackground = true
            window.isOpaque = false
            window.backgroundColor = .clear
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            let host = StackHost(rootView: StackView(history: history, app: self))
            host.registerForDraggedTypes([.string, .rtf, .html, .URL, .fileURL, .tiff, .png, .pdf, .color]
                                         + Capture.alternateTextTypes)
            window.contentView = host
            window.sharingType = .none
            stackPanel = window
        }
        guard let window = stackPanel else { return }
        let frame = (window.isVisible ? window.screen ?? display : display).visibleFrame
        let width: CGFloat = 340
        let height: CGFloat
        if history.stack.state == .paused { height = history.stackError == nil ? 50 : 84 }
        else { height = CGFloat(88 + min(history.stack.entries.count, 6) * 44) }
        let corner = window.isVisible ? NSPoint(x: window.frame.minX, y: window.frame.maxY) :
            NSPoint(x: frame.maxX - width - 20, y: frame.maxY - 20)
        let x = max(frame.minX, min(corner.x, frame.maxX - width))
        let y = max(frame.minY, min(corner.y, frame.maxY) - height)
        window.setFrame(NSRect(x: x, y: y, width: width, height: height), display: true)
        window.orderFrontRegardless()
    }
}

struct SplitMenu: View {
    let clip: Clip
    let app: AppController
    var entryID: UUID?

    var body: some View {
        let breaks: [StaticString] = ["\n", "\r", "\u{0B}", "\u{0C}", "\u{85}", "\u{2028}", "\u{2029}"]
        let tabs = clip.hasTextMarker("\t")
        let lines = breaks.contains(where: clip.hasTextMarker)
        let commas = clip.hasTextMarker(",")
        let semicolons = clip.hasTextMarker(";")
        if lines || tabs || commas || semicolons {
            Menu(entryID == nil ? "Split into Stack" : "Split Item") {
                if lines { Button("By Line") { split(.lines) } }
                if tabs { Button("By Tab and Line") { split(.cells) } }
                if commas { Button("By Comma (CSV)") { split(.commas) } }
                if semicolons { Button("By Semicolon") { split(.semicolons) } }
            }
        }
    }

    private func split(_ mode: PasteStack.Split) {
        if app.history.splitIntoStack(clip.id, by: mode, replacing: entryID), entryID == nil {
            app.dismiss()
        }
    }
}

// Read the whole drag pasteboard at drop time so privacy markers on later items also apply.
final class StackHost: NSHostingView<StackView> {
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        let history = rootView.history
        let accept = sender.draggingSourceOperationMask.contains(.copy) && !history.paused &&
            history.stack.state == .collecting
        rootView.targeted = accept
        return accept ? .copy : []
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        rootView.targeted ? .copy : []
    }

    override func draggingExited(_ sender: NSDraggingInfo?) { rootView.targeted = false }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool { rootView.targeted }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        defer { rootView.targeted = false }
        guard rootView.targeted, sender.draggingSourceOperationMask.contains(.copy) else { return false }
        return rootView.history.addDropToStack(sender.draggingPasteboard, source: .frontmost)
    }
}

struct StackView: View {
    @ObservedObject var history: History
    let app: AppController
    var targeted = false

    private var stack: PasteStack { history.stack }
    private var paused: Bool { stack.state == .paused }

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                Label(paused ? "Stack paused" : "Stack", systemImage: "square.stack.3d.up").bold()
                Text(stack.entries.count.formatted()).foregroundStyle(.secondary).monospacedDigit()
                Spacer()
                if paused {
                    Button("Resume") { app.toggleStackPause() }.fontWeight(.medium)
                } else {
                    if !stack.entries.isEmpty {
                        Button { app.editStack() } label: { Image(systemName: "square.and.pencil") }
                            .accessibilityLabel("Edit stack in Paste Special")
                            .help("Edit and join the stack in Paste Special")
                            .disabled(stack.entries.contains { history.library.clips[$0.clipID]?.canUsePasteSpecial != true })
                    }
                    Button { history.stack.undo() } label: { Image(systemName: "arrow.uturn.backward") }
                        .accessibilityLabel("Undo last stack edit")
                        .help("Undo last stack edit").disabled(!stack.canUndo)
                    Button { history.stack.reverse() } label: { Image(systemName: "arrow.up.arrow.down") }
                        .accessibilityLabel("Reverse order")
                        .help("Reverse order").disabled(stack.entries.count < 2)
                    Button { app.toggleStackPause() } label: { Image(systemName: "pause.fill") }
                        .accessibilityLabel("Pause stack")
                        .help("Pause this stack and release its shortcuts")
                }
                Button { app.endStack() } label: { Image(systemName: "xmark.circle.fill") }
                    .accessibilityLabel("End stack").help("End stack")
            }.frame(height: 24)
            if paused, let error = history.stackError {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.caption).frame(maxWidth: .infinity, alignment: .leading)
            } else if !paused {
                if !stack.entries.isEmpty {
                    ScrollView {
                        LazyVStack(spacing: 4) {
                            ForEach(Array(stack.entries.enumerated()), id: \.element.id) { index, entry in
                                if let clip = history.library.clips[entry.clipID] {
                                    row(clip, entry: entry, index: index)
                                }
                            }
                        }
                    }
                }
                HStack {
                    if let error = history.stackError {
                        Label(error, systemImage: "exclamationmark.triangle")
                            .font(.caption).lineLimit(2).fixedSize(horizontal: false, vertical: true).help(error)
                    } else if history.useClipboardForPasteKey && history.directPasteEnabled && !stack.entries.isEmpty {
                        Text("⌘V uses the clipboard").font(.caption)
                        Button("Use Stack") { history.stack.start() }.font(.caption).buttonStyle(.link)
                            .help("The last copy was skipped. Use ⌘V for the stack again.")
                    } else {
                        Text(hint).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if !stack.entries.isEmpty {
                        Button(history.directPasteEnabled ? "Paste All" : "Copy All") { app.pasteStack(nil) }
                            .buttonStyle(.bordered).controlSize(.small).fixedSize()
                            .help(history.stackShortcuts[.all].map { "Paste all  \($0.label)" } ?? "Use all items in order")
                    }
                }.frame(height: 24)
            }
        }
        .padding(13).frame(maxWidth: .infinity, maxHeight: .infinity)
        .buttonStyle(.plain).background(Glass()).clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay {
            if targeted {
                RoundedRectangle(cornerRadius: 16).strokeBorder(Color.accentColor, lineWidth: 3)
                    .allowsHitTesting(false)
            }
        }
    }

    private var hint: String {
        if stack.entries.isEmpty {
            if history.paused { return "Resume History to collect new copies." }
            if history.clipboardAccessDenied { return "Clipboard access is off. Drop items here." }
            return "Copy or drop items to add them here."
        }
        if !history.directPasteEnabled { return "Double-click an item to copy" }
        guard let next = history.stackShortcuts[.next] else { return "Double-click an item to paste" }
        if history.paused { return "History paused · \(next.label) pastes next" }
        return "\(next.label) pastes the next item"
    }

    private func row(_ clip: Clip, entry: PasteItem, index: Int) -> some View {
        let label = clip.title.isEmpty && !clip.text.isEmpty ? clip.text : clip.label
        let text = String((entry.fragment ?? label).prefix(140))
        return HStack(spacing: 8) {
            HStack(spacing: 8) {
                Text("\(index + 1)").monospacedDigit().foregroundStyle(.secondary)
                Image(systemName: entry.fragment == nil ? clip.kind.symbol : Kind.text.symbol)
                Text(verbatim: text).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Item \(index + 1), \(text)")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { app.pasteStack(entry.id) }
            Button { history.stack.move(entry.id, by: -1) } label: { Image(systemName: "arrow.up") }
                .accessibilityLabel("Move item \(index + 1) up")
                .help("Move up").disabled(index == 0)
            Button { history.stack.move(entry.id, by: 1) } label: { Image(systemName: "arrow.down") }
                .accessibilityLabel("Move item \(index + 1) down")
                .help("Move down").disabled(index == stack.entries.count - 1)
            Button { history.stack.remove(entry.id) } label: { Image(systemName: "xmark") }
                .accessibilityLabel("Remove item \(index + 1) from stack")
                .help("Remove from stack")
        }
        .padding(.horizontal, 9).frame(height: 40)
        .background(.primary.opacity(index == 0 ? 0.12 : 0.05), in: RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle()).onTapGesture(count: 2) { app.pasteStack(entry.id) }
        .contextMenu {
            if entry.fragment == nil && clip.canPasteText {
                SplitMenu(clip: clip, app: app, entryID: entry.id)
            }
        }
    }
}

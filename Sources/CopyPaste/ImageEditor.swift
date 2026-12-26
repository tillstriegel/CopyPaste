import AppKit
import Carbon
import Combine
import SwiftUI

extension AppController {
    func editItem(_ id: UUID) {
        guard let clip = history.library.clips[id], clip.kind == .image else {
            editText(id)
            return
        }
        let presentation = history.presentation
        // Start the modal loop outside the current dispatch callback. The image
        // reader and PNG encoder must be able to return to the main queue.
        RunLoop.main.perform(inModes: [.default]) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.panel.isVisible, !self.dialogOpen, self.history.rotating == nil,
                      self.history.presentation == presentation,
                      self.history.library.clips[id]?.fingerprint == clip.fingerprint else { return }
                ImageEditor(clip: clip, history: self.history).run(in: self)
            }
        }
    }
}

private extension ClipReader {
    func imageForEditing(_ clip: Clip) throws -> (EditableImage, CGImage) {
        let source = try EditableImage(payload(for: clip))
        return (source, try source.preview())
    }

    func previewPNG(_ item: Capture) throws -> CGImage {
        try EditableImage(item.payload).preview()
    }
}

@MainActor
final class ImageEditor: NSObject, ObservableObject, NSWindowDelegate {
    enum Output { case preview, copy, save }

    private let clip: Clip
    private let history: History
    private let presentation: Int
    private weak var window: NSWindow?
    private var operation: Task<Void, Never>?
    private var source: EditableImage?
    @Published private(set) var image: CGImage?
    @Published private(set) var result: (item: Capture, image: CGImage)?
    @Published private(set) var exporting = false
    @Published private(set) var error: String?
    @Published var draft = ImageDraft(size: .zero)
    @Published var drawing: ImageEdits?
    var ready: Bool { image != nil && !exporting && drawing == nil }

    init(clip: Clip, history: History) {
        self.clip = clip
        self.history = history
        presentation = history.presentation
    }

    func run(in app: AppController) {
        let screen = ShelfPanel.display()?.visibleFrame ?? app.panel.frame
        let width = min(960, screen.width - 40)
        let height = min(680, screen.height - 70)
        let frame = NSRect(x: screen.midX - width / 2, y: screen.midY - height / 2, width: width, height: height)
        let window = NSPanel(contentRect: frame, styleMask: [.titled, .closable, .resizable],
                             backing: .buffered, defer: false)
        self.window = window
        window.delegate = self
        window.title = "Edit Image"
        window.level = .popUpMenu
        window.sharingType = .none
        window.isRestorable = false
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.collectionBehavior = [.fullScreenAuxiliary, .transient]
        window.contentMinSize = NSSize(width: min(570, width), height: min(340, height))
        window.contentView = NSHostingView(rootView: ImageEditorView(editor: self))
        // The clipboard timer can expire the source while the user is editing.
        let changes = history.$library.sink { [weak self] library in
            self?.validateSource(in: library)
        }
        let response = app.withDialog(window) {
            operation = Task { await load() }
            return NSApp.runModal(for: window)
        }
        changes.cancel()
        operation?.cancel()
        window.orderOut(nil)
        window.contentView = nil
        window.delegate = nil
        if response == .alertSecondButtonReturn { app.dismiss() }
    }

    func windowWillClose(_ notification: Notification) {
        if let window, NSApp.modalWindow === window { cancel() }
    }

    func cancel() {
        operation?.cancel()
        NSApp.stopModal(withCode: .cancel)
    }

    private var active: Bool {
        !Task.isCancelled && !history.sessionInactive && history.presentation == presentation &&
            validateSource(in: history.library)
    }

    @discardableResult
    private func validateSource(in library: Library) -> Bool {
        guard let window, NSApp.modalWindow === window else { return false }
        guard library.clips[clip.id]?.fingerprint == clip.fingerprint else {
            history.notice = "The original image changed or expired. No edits were saved."
            cancel()
            return false
        }
        return true
    }

    private func load() async {
        do {
            let (source, preview) = try await history.reader.imageForEditing(clip)
            guard active else { return }
            self.source = source
            draft = ImageDraft(size: source.size)
            image = preview
        } catch {
            if active { self.error = error.localizedDescription }
        }
    }

    func export(_ output: Output) {
        guard ready, let source, !draft.edits.isEmpty, active else { return }
        if output == .preview, result != nil {
            result = nil
            error = nil
            return
        }
        let edits = draft.edits
        let version = history.board.changeCount
        exporting = true
        error = nil
        operation = Task {
            defer { exporting = false }
            do {
                // Reuse the exact bytes that the user reviewed.
                let item: Capture
                if let result { item = result.item }
                else { item = try await source.output(edits) }
                guard active else { return }
                switch output {
                case .preview:
                    let preview = try await history.reader.previewPNG(item)
                    if active { result = (item, preview) }
                case .copy:
                    guard history.board.changeCount == version else { throw Capture.clipboardChanged }
                    guard history.copyWithoutSaving({ [item] }) else {
                        error = history.notice ?? "Could not copy the edited image."
                        return
                    }
                    NSApp.stopModal(withCode: .alertSecondButtonReturn)
                case .save:
                    var saved = item.clip
                    saved.date = Date()
                    guard history.saveNewItem(Capture(clip: saved, payload: item.payload), preserving: [clip.id]) else {
                        error = history.notice ?? "Could not save the edited image."
                        return
                    }
                    NSApp.stopModal(withCode: .alertFirstButtonReturn)
                }
            } catch {
                if active { self.error = error.localizedDescription }
            }
        }
    }

    func handleKey(_ key: String, code: Int, modifiers: NSEvent.ModifierFlags, repeating: Bool) -> Bool {
        // A second key can arrive before SwiftUI updates the buttons.
        if key == "z", modifiers == .command || modifiers == [.shift, .command] {
            if ready && result == nil && !repeating {
                if modifiers.contains(.shift) { draft.redo() } else { draft.undo() }
            }
            return true
        }
        if modifiers == .command {
            switch key {
            case "w": cancel()
            case "c": if !repeating { export(.copy) }
            case "s": if !repeating { export(.save) }
            default: return false
            }
            return true
        }
        if code == kVK_Space && modifiers.isEmpty {
            if !repeating { export(.preview) }
            return true
        }
        guard result == nil else { return false }
        if ready && modifiers.isEmpty && !repeating {
            switch key {
            case "a": draft.addCenteredArea(); return true
            case "c": draft.tool = .crop; return true
            case "b": draft.tool = .cover; return true
            default: break
            }
        }
        guard ready, draft.selection != nil, modifiers.isDisjoint(with: [.control, .command]) else { return false }
        let step: CGFloat = modifiers.contains(.option) ? 10 : 1
        let resize = modifiers.contains(.shift)
        switch code {
        case kVK_LeftArrow: draft.adjust(dx: -step, dy: 0, resize: resize)
        case kVK_RightArrow: draft.adjust(dx: step, dy: 0, resize: resize)
        case kVK_UpArrow: draft.adjust(dx: 0, dy: -step, resize: resize)
        case kVK_DownArrow: draft.adjust(dx: 0, dy: step, resize: resize)
        default: return false
        }
        return true
    }
}

extension ImageEditor {
    var selectionDescription: String {
        let edits = drawing ?? draft.edits
        if let result {
            let size = edits.crop?.size ?? draft.size
            let bytes = ByteCountFormatter.string(fromByteCount: Int64(result.item.payload.size), countStyle: .file)
            return "\(Int(size.width)) × \(Int(size.height)) px  ·  \(bytes)"
        }
        let area = draft.tool == .cover ? edits.covers.last : edits.crop
        guard let area else { return "\(Int(draft.size.width)) × \(Int(draft.size.height)) px" }
        return "\(Int(area.width)) × \(Int(area.height)) px  ·  x \(Int(area.minX))  y \(Int(area.minY))"
    }
}

private struct ImageEditorView: View {
    @ObservedObject var editor: ImageEditor
    @State private var zoom: CGFloat = 1

    var body: some View {
        if editor.image == nil, let error = editor.error {
            ContentUnavailableView {
                Label("Can’t edit this image", systemImage: "photo")
            } description: {
                Text(error)
            } actions: {
                Button("Close", action: editor.cancel).keyboardShortcut(.cancelAction)
            }
        } else {
            workspace
        }
    }

    private var workspace: some View {
        VStack(spacing: 0) {
            tools.disabled(!editor.ready)
            Divider()
            ZStack {
                Color(nsColor: .underPageBackgroundColor)
                if let image = editor.result?.image ?? editor.image {
                    canvas(image)
                } else if editor.error == nil {
                    ProgressView("Opening image…")
                }
                if editor.exporting {
                    ProgressView("Preparing PNG…").padding(20)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                }
            }
            Divider()
            if let error = editor.error {
                Text(error).foregroundStyle(.red).padding([.top, .horizontal], 12)
            }
            actions
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .onChange(of: editor.result != nil) { zoom = 1 }
    }

    private var tools: some View {
        HStack(spacing: 10) {
            if editor.result == nil {
                editingTools
                Button("Preview PNG", systemImage: "eye") { editor.export(.preview) }
                    .disabled(editor.draft.edits.isEmpty).help("Preview the finished PNG  Space")
            } else {
                Button("Back to Editing", systemImage: "chevron.left") { editor.export(.preview) }
                    .labelStyle(.titleAndIcon).help("Back to editing  Space")
                Spacer()
                Text("PNG Preview").foregroundStyle(.secondary)
            }
            Divider().frame(height: 18)
            Button("Zoom out", systemImage: "minus.magnifyingglass") { zoom = max(1, zoom / 2) }
                .disabled(zoom == 1).keyboardShortcut("-").help("Zoom out  ⌘−")
            Button("Fit") { zoom = 1 }.disabled(zoom == 1).keyboardShortcut("0").help("Fit image  ⌘0")
            Button("Zoom in", systemImage: "plus.magnifyingglass") { zoom = min(8, zoom * 2) }
                .disabled(zoom == 8).keyboardShortcut("=").help("Zoom in  ⌘=")
        }
        .labelStyle(.iconOnly).controlSize(.small).padding(12)
    }

    @ViewBuilder private var editingTools: some View {
        Picker("Tool", selection: $editor.draft.tool) {
            ForEach(ImageTool.allCases, id: \.self) { tool in Text(tool.rawValue).tag(tool) }
        }
        .labelsHidden().pickerStyle(.segmented).fixedSize()
        .help("Crop  C    Cover with black  B")
        Button("Add Area", systemImage: "plus.rectangle") { editor.draft.addCenteredArea() }
            .labelStyle(.titleAndIcon)
            .help("Add a centered area with A. Move it with arrows, hold Shift to resize or Option for ten pixels.")
        Spacer()
        Button("Undo", systemImage: "arrow.uturn.backward") { editor.draft.undo() }
            .disabled(!editor.draft.canUndo).keyboardShortcut("z").help("Undo  ⌘Z")
        Button("Redo", systemImage: "arrow.uturn.forward") { editor.draft.redo() }
            .disabled(!editor.draft.canRedo).keyboardShortcut("z", modifiers: [.command, .shift]).help("Redo  ⇧⌘Z")
        Button("Reset") { editor.draft.apply(ImageEdits()) }
            .disabled(editor.draft.edits.isEmpty).help("Remove the crop and all covers")
    }

    private func canvas(_ image: CGImage) -> some View {
        GeometryReader { area in
            let size = editor.result == nil ? editor.draft.size : editor.draft.edits.crop?.size ?? editor.draft.size
            let fit = min(max(1, area.size.width - 32) / size.width, max(1, area.size.height - 32) / size.height)
            ScrollView([.horizontal, .vertical]) {
                Group {
                    if editor.result != nil {
                        Image(decorative: image, scale: 1).resizable().accessibilityLabel("Finished PNG")
                    } else {
                        ImageCanvas(editor: editor, image: image)
                    }
                }
                    .frame(width: size.width * fit * zoom, height: size.height * fit * zoom)
                    .background(Color(nsColor: .textBackgroundColor))
                    .shadow(color: .black.opacity(0.18), radius: 5, y: 1)
                    .padding(16)
                    .frame(minWidth: area.size.width, minHeight: area.size.height)
            }
            .defaultScrollAnchor(.center)
        }
    }

    private var actions: some View {
        HStack(spacing: 10) {
            if editor.image != nil {
                VStack(alignment: .leading, spacing: 3) {
                    Text(editor.selectionDescription).monospacedDigit()
                    Text(instruction)
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Button("Cancel", action: editor.cancel).keyboardShortcut(.cancelAction)
            Group {
                Button("Save as New") { editor.export(.save) }
                    .keyboardShortcut("s").help("Save a new PNG in the library  ⌘S")
                Button("Copy PNG") { editor.export(.copy) }
                    .keyboardShortcut("c").buttonStyle(.borderedProminent)
                    .help("Copy only the finished PNG. The original stays in the library.  ⌘C")
            }
            .disabled(!editor.ready || editor.draft.edits.isEmpty)
        }
        .padding(12)
    }

    private var instruction: String {
        if editor.result != nil { return "The original stays in your library." }
        if editor.draft.tool == .cover { return "Drag to cover details with solid black." }
        if editor.draft.edits.crop == nil { return "Drag to select the area to keep." }
        return "Drag inside to move or use a corner to resize."
    }
}

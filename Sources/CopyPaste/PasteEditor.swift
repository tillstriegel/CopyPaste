import AppKit
import SwiftUI

extension AppController {
    private func canStartDraft() -> Bool {
        guard history.draft == nil, history.projectPicker == nil, !dialogOpen else { return false }
        history.expireDraft(at: Date())
        return history.heldDraft == nil || prompt("Replace the unfinished draft?",
            message: "Starting a new draft discards your previous edits.",
            action: "Replace Draft", destructive: true)
    }

    func resumeDraft() {
        guard history.heldDraft != nil else { return }
        closePreview()
        panel.makeFirstResponder(nil)
        history.resumeDraft()
    }

    func showPasteSpecial(_ ids: [UUID], fillFields: Bool = false) {
        guard canStartDraft(), panel.isVisible else { return }
        do {
            let draft = try history.makeDraft(ids)
            closePreview()
            panel.makeFirstResponder(nil)
            history.notice = nil
            history.heldDraft = nil
            history.draft = draft
            if fillFields { fillDraftFields() }
        } catch { history.notice = error.localizedDescription }
    }

    func editStack() {
        guard canShowStack, canStartDraft(), history.stack.state == .collecting else { return }
        // Opening the shelf can capture a copy and expire an older entry.
        showPanel()
        guard history.stack.state == .collecting else { dismiss(); return }
        do {
            let draft = try history.makeStackDraft()
            history.notice = nil
            history.heldDraft = nil
            history.draft = draft
        } catch { history.notice = error.localizedDescription }
    }

    func cancelDraft() {
        let returnToStack = history.draft?.stackEntries.isEmpty == false
        panel.makeFirstResponder(nil)
        history.draft = nil
        if returnToStack { dismiss() }
    }

    func submitDraft(copyOnly: Bool) {
        guard let draft = history.draft, draft.ready else { return }
        paste(draft.ids, format: .plain, copyOnly: copyOnly, asText: draft.text, stackEntries: draft.stackEntries)
    }
}

struct PasteEditor: View {
    @ObservedObject var draft: PasteDraft
    let app: AppController
    let notice: String?
    let direct: Bool
    @State private var replacing = false

    var body: some View {
        VStack(spacing: 12) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    title
                    if draft.parts.count > 1 {
                        Divider().frame(height: 18)
                        joinControls.disabled(draft.hasEdits)
                    }
                    Spacer()
                    transforms
                }
                VStack(spacing: 10) {
                    HStack { title; Spacer(); transforms }
                    if draft.parts.count > 1 {
                        HStack { joinControls.disabled(draft.hasEdits); Spacer() }
                    }
                }
            }
            .disabled(draft.transformation != nil || replacing)
            DraftFindBar(finder: draft.finder).disabled(draft.transformation != nil)
            GeometryReader { space in
                HStack(spacing: 14) {
                    if space.size.width > 700 {
                        sources.frame(width: min(390, space.size.width * 0.32))
                            .disabled(draft.transformation != nil || replacing)
                    }
                    DraftTextView(draft: draft, history: app.history)
                        .background(Color(nsColor: .textBackgroundColor))
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.accentColor, lineWidth: 2)
                            .allowsHitTesting(false))
                }
            }
            footer
        }.padding(18)
        .onReceive(draft.finder.$replacing) { replacing = $0 }
        .onDisappear { draft.transformation?.cancel() }
    }

    private var title: some View {
        Label("Paste Special", systemImage: "doc.on.clipboard").font(.headline).fixedSize()
    }

    @ViewBuilder private var transforms: some View {
        Button("Find", systemImage: "magnifyingglass") { draft.finder.toggle() }
            .fixedSize().help("Find and replace  ⌘F")
        Menu("Fields") {
            Button("Insert Field") { draft.insertField() }
            Button("Fill In Fields…   ⇧⌘F") { app.fillDraftFields() }.disabled(draft.text.isEmpty)
        }.fixedSize().help("Reuse text with fields such as {{Name}}")
        Button("Reset Edits") { draft.resetEdits() }.disabled(!draft.hasEdits).fixedSize()
        Menu("Transform") {
            ForEach(TextTransform.allCases, id: \.self) { transform in
                Button(transform.rawValue) { draft.transform(transform) }
            }
        }.fixedSize().disabled(draft.text.isEmpty).help("Transform text")
    }

    @ViewBuilder private var joinControls: some View {
        Picker("Join with", selection: Binding(get: { draft.separator }, set: { draft.join(with: $0) })) {
            ForEach(PasteDraft.Separator.allCases, id: \.self) { separator in
                Text(separator.rawValue).tag(separator)
            }
        }.fixedSize()
        if draft.separator == .custom {
            TextField("Separator", text: Binding(get: { draft.customSeparator }, set: { draft.join(with: .custom, custom: $0) }))
                .textFieldStyle(.roundedBorder).frame(width: 92)
        }
        Button("Reverse", systemImage: "arrow.up.arrow.down") { draft.reverse() }.fixedSize()
    }

    private var sources: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(draft.parts.count == 1 ? "Original" : "\(draft.parts.count) items in paste order")
                .font(.subheadline.bold()).foregroundStyle(.secondary)
            ScrollView {
                LazyVStack(spacing: 6) {
                    ForEach(Array(draft.parts.enumerated()), id: \.element.id) { index, part in
                        HStack(alignment: .top, spacing: 9) {
                            Image(systemName: part.kind.symbol).frame(width: 18, height: 18)
                                .foregroundStyle(.secondary).accessibilityHidden(true)
                            Text(verbatim: String(part.text.prefix(600)))
                                .lineLimit(draft.parts.count == 1 ? 14 : 2)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            if draft.parts.count > 1 {
                                Button { draft.move(part.id, by: -1) } label: { Image(systemName: "arrow.up") }
                                    .accessibilityLabel("Move item \(index + 1) up")
                                    .help("Move up").disabled(draft.hasEdits || part.id == draft.parts.first?.id)
                                Button { draft.move(part.id, by: 1) } label: { Image(systemName: "arrow.down") }
                                    .accessibilityLabel("Move item \(index + 1) down")
                                    .help("Move down").disabled(draft.hasEdits || part.id == draft.parts.last?.id)
                            }
                        }
                        .buttonStyle(.plain)
                        .padding(11).background(.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
                    }
                }
            }
            if draft.hasEdits && draft.parts.count > 1 {
                Text("Reset edits to change the order or separator.").font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 12) {
            if let task = draft.transformation {
                ProgressView().controlSize(.small)
                Text("Changing text…")
                Button("Stop") { task.cancel() }
            } else if let notice = draft.editError ?? notice {
                Label(notice, systemImage: "exclamationmark.triangle")
                    .font(.callout).lineLimit(5)
                    .help(notice)
            } else {
                let length = Capture.textLength(draft.text)
                ViewThatFits(in: .horizontal) {
                    if draft.hasEdits {
                        Text("\(length)  ·  Plain text     If you switch apps, resume within 5 minutes.")
                    } else {
                        Text("\(length)  ·  Plain text     Originals stay unchanged.")
                    }
                    Text("\(length)  ·  Plain text")
                    Text(length)
                }
            }
            Spacer(minLength: 0)
            Button("Cancel") { app.cancelDraft() }.help("Cancel  Esc")
            Button("Save Clip") {
                if app.history.saveDraft() { app.panel.makeFirstResponder(nil) }
            }
            .disabled(!draft.ready).help("Save this text to the library without pasting  ⌘S")
            if direct {
                Button("Copy") { app.submitDraft(copyOnly: true) }.disabled(!draft.ready)
            }
            Button(direct ? "Paste  ⌘↩" : "Copy  ⌘↩") {
                app.submitDraft(copyOnly: !direct)
            }
            .buttonStyle(.borderedProminent).disabled(!draft.ready)
        }.lineLimit(1)
    }
}

private struct DraftTextView: NSViewRepresentable {
    @ObservedObject var draft: PasteDraft
    let history: History

    func makeCoordinator() -> Coordinator { Coordinator(draft: draft) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = ClipTextView.scrollableTextView()
        guard let editor = scroll.documentView as? ClipTextView else { return scroll }
        draft.finder.editor = editor
        editor.copyText = { [history, draft] text in
            history.write(draft.ids, plain: true, copyOnly: true, asText: text) != nil
        }
        editor.isRichText = false
        editor.allowsUndo = true
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.isAutomaticSpellingCorrectionEnabled = false
        editor.textContainerInset = NSSize(width: 12, height: 14)
        editor.font = .systemFont(ofSize: 16)
        editor.string = draft.text
        if let selection = draft.selectionToRestore, selection.location != NSNotFound,
           NSMaxRange(selection) <= editor.string.utf16.count {
            editor.setSelectedRange(selection)
            editor.scrollRangeToVisible(selection)
            draft.selectionToRestore = nil
        }
        editor.delegate = context.coordinator
        editor.setAccessibilityLabel("Text to paste")
        DispatchQueue.main.async { editor.window?.makeFirstResponder(editor) }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let editor = scroll.documentView as? ClipTextView else { return }
        // A keystroke already changed the text view. Only compare the full
        // document for changes made outside it, such as a transform.
        guard context.coordinator.revision != draft.revision else { return }
        context.coordinator.revision = draft.revision
        if !(context.coordinator.joined as NSString).isEqual(to: draft.joined) {
            // Changing the source order or separator starts a new undo history.
            context.coordinator.joined = draft.joined
            editor.string = draft.text
            context.coordinator.undo.removeAllActions()
        } else if !(editor.string as NSString).isEqual(to: draft.text) {
            editor.applyDraftEdit(draft.text, in: NSRange(location: 0, length: editor.string.utf16.count))
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        let draft: PasteDraft
        let undo = UndoManager()
        var joined: String
        var revision: Int

        init(draft: PasteDraft) {
            self.draft = draft
            joined = draft.joined
            revision = draft.revision
            super.init()
            // A non-key panel can miss the text change after undo or redo.
            // Update the draft before Copy, Paste or Save can use the old text.
            for name in [Notification.Name.NSUndoManagerDidUndoChange, .NSUndoManagerDidRedoChange] {
                NotificationCenter.default.addObserver(self, selector: #selector(textDidChange(_:)), name: name, object: undo)
            }
        }
        func undoManager(for view: NSTextView) -> UndoManager? { undo }
        func textDidChange(_ notification: Notification) {
            guard let editor = draft.finder.editor, editor.delegate === self else { return }
            let text = editor.string
            // Compare the editor's UTF-16 directly, then keep one UTF-8 copy
            // for character counts, transforms and comparisons with the original.
            if !(text as NSString).isEqual(to: draft.text) {
                draft.text = String(decoding: text.utf8, as: UTF8.self)
                revision = draft.revision
            }
        }
    }
}

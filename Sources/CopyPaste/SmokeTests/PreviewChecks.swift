#if DEBUG
import AppKit
import Carbon
import Quartz

extension SmokeTest {
    func testSelectionPreview(_ app: AppController) async {
        let panel = app.panel
        let original = history.copyOnlyMode
        history.copyOnlyMode = true
        defer { app.dismiss(); history.copyOnlyMode = original }
        guard let last = history.add(.text("Last admission at 17:00.")),
              let middle = history.add(.text("Walking tour at 11:30.")),
              let first = history.add(.text("Doors open at 9:00.")) else {
            check(false, "Prepare a selection for preview")
            return
        }
        let before = history.library
        let version = board.changeCount
        app.showPanel()
        history.select(first)
        history.select(last, extend: true)
        key(panel, kVK_Space, text: " ")
        await settle()
        let combined = "Doors open at 9:00.\nWalking tour at 11:30.\nLast admission at 17:00."
        check(history.selected == [first, middle, last] && history.cursor == last &&
              app.preview?.textPreview?.string == combined, "Space previews all selected items in paste order")
        history.select(middle, toggle: true)
        await settle()
        let remaining = "Doors open at 9:00.\nLast admission at 17:00."
        check(app.preview?.textPreview?.string == remaining && board.changeCount == version,
              "Changing the selection updates the preview without writing to the clipboard")
        key(panel, kVK_Escape)
        check(app.preview == nil && panel.isVisible && history.selected == [first, last],
              "Close the preview without collapsing a selection")
        key(panel, kVK_Return, text: "\r")
        check(board.string(forType: .string) == remaining && history.library == before,
              "Copy the same selection after closing the preview")
    }

    func testComparison(_ app: AppController) async {
        let line = String(repeating: "Meet at the main entrance.\n", count: 58)
        let a = "Morning\n" + line + "Tickets now available at the desk."
        let b = "Evening\n" + line + "Tickets now available online at the desk."
        guard let second = history.add(.text(b)), let first = history.add(.text(a)) else {
            check(false, "Prepare two revisions")
            return
        }
        let before = history.library
        let version = board.changeCount
        app.showPanel()
        defer { app.dismiss() }
        history.select(first)
        history.select(second, toggle: true)
        if #available(macOS 14.4, *) {
            guard let menu = app.itemActionsMenu(),
                  let index = menu.items.firstIndex(where: { $0.title == "Compare Text" }) else {
                check(false, "Offer Compare Text for two text items")
                return
            }
            menu.performActionForItem(at: index)
        } else {
            app.showPreview(second, selectionMode: .compare)
        }
        await settle()
        func panes(_ view: NSView) -> [ClipTextView] {
            if let text = view as? ClipTextView { return [text] }
            return view.subviews.flatMap { panes($0) }
        }
        guard let preview = app.preview, let content = preview.contentView else {
            check(false, "Open a comparison")
            return
        }
        let views = panes(content)
        guard views.map(\.string) == [a, b] else { check(false, "Both revisions in paste order"); return }
        key(app.panel, kVK_DownArrow, modifiers: .option)
        await settle()
        preview.setContentSize(NSSize(width: 445, height: 230))
        await settle()
        check(isVisible((a as NSString).range(of: "available"), in: views[0]) &&
              isVisible((b as NSString).range(of: "online"), in: views[1]),
              "Keep both sides of an insertion in view after resizing")
        key(app.panel, kVK_UpArrow, modifiers: .option)
        await settle()
        check(views.allSatisfy { isVisible(NSRange(location: 0, length: 1), in: $0) },
              "Return to the first change in both revisions")
        check(history.library == before && board.changeCount == version && history.selected == [first, second],
              "Comparing text preserves both items and the clipboard")
    }

    func testLongMatch(_ app: AppController) async {
        let panel = app.panel
        let line = "Before the match, compare the first proof with the final exhibition layout.\n"
        let text = String(repeating: line, count: 120) + "Find the quiet café in the park.\n" +
            String(repeating: "After the match.\n", count: 80) + "Meet at the quiet café tomorrow."
        history.add(.text(text))
        history.layout = .list
        app.showPanel()
        history.filter.query = "\"quiet cafe\""
        await settle()
        guard let view = panel.contentView.flatMap(previewText) as? ClipTextView, let layout = view.layoutManager else {
            check(false, "Text preview available")
            app.dismiss()
            return
        }
        let range = (view.string as NSString).range(of: "quiet café")
        guard range.location != NSNotFound else { check(false, "Matched text in preview"); app.dismiss(); return }
        check(isVisible(range, in: view), "Scroll the preview to a distant match")
        check(layout.temporaryAttribute(.backgroundColor, atCharacterIndex: range.location, effectiveRange: nil) != nil,
              "Highlight the matched phrase")
        let last = (view.string as NSString).range(of: "quiet café", options: .backwards)
        check(last != range && layout.temporaryAttribute(.backgroundColor, atCharacterIndex: last.location, effectiveRange: nil) != nil,
              "Highlight later occurrences of a phrase")
        snapshot(panel, "long-match")
        let original = panel.frame
        panel.setFrame(NSRect(x: original.minX, y: original.minY, width: 850, height: 320), display: true)
        await settle()
        check(isVisible(range, in: view), "Keep a highlighted passage visible after text wraps at a new width")
        panel.setFrame(original, display: true)
        await settle()
        panel.makeFirstResponder(app.search)
        key(panel, kVK_DownArrow, modifiers: .option)
        await settle()
        check(isVisible(last, in: view) && app.search?.currentEditor() != nil && history.cursor == history.results.first?.id,
              "Move to the next match without leaving search or changing clips")
        key(panel, kVK_DownArrow, modifiers: .option)
        await settle()
        check(isVisible(range, in: view), "Wrap from the final match to the first")
        key(panel, kVK_UpArrow, modifiers: .option)
        await settle()
        check(isVisible(last, in: view), "Step back to the last match")
        panel.makeFirstResponder(view)
        view.setSelectedRange(range)
        let prior = history.library
        view.copy(nil)
        history.poll(source: .local)
        check(board.string(forType: .string) == "quiet café" && prior == history.library &&
              board.types?.contains(.init("org.nspasteboard.TransientType")) == true,
              "Context menu copy keeps preview selections out of history")
        let version = board.changeCount
        key(panel, kVK_ANSI_C, text: "c", modifiers: .command)
        check(board.changeCount != version && board.string(forType: .string) == "quiet café" && prior == history.library,
              "Copy only the selected preview text")
        app.dismiss()
        app.showPanel()
        let frame = panel.frame
        var matchesVisible = true
        for width in [680, 850, 680, 980] {
            panel.setFrame(NSRect(x: frame.minX, y: frame.minY, width: CGFloat(width), height: 360), display: true)
            history.filter.query = "exhibition"
            try? await Task.sleep(for: .milliseconds(130))
            history.filter.query = "\"quiet cafe\""
            panel.setFrame(frame, display: true)
            try? await Task.sleep(for: .milliseconds(220))
            guard let current = panel.contentView.flatMap(previewText), current.string == text,
                  isVisible(range, in: current) else { matchesVisible = false; break }
        }
        check(matchesVisible, "Reveal the distant match after repeated resizes and query changes")
        app.dismiss()
    }

    func testLongLine(_ app: AppController) async {
        let panel = app.panel
        let gap = String(repeating: "Unbroken text. 大きな美術館 🌅 ", count: 4_500)
        let text = gap + "Quiet café tomorrow. " + gap + "Quiet café today."
        history.add(.text(text))
        history.layout = .list
        app.showPanel()
        defer { app.dismiss() }
        history.filter.query = "\"quiet cafe\""
        await settle()
        guard let view = panel.textPreview else { check(false, "Long line preview"); return }
        func shows(_ phrase: String) -> Bool {
            let range = (view.string as NSString).range(of: phrase)
            return range.location != NSNotFound && isVisible(range, in: view)
        }
        check(view.string.utf8.count < text.utf8.count && shows("Quiet café tomorrow"),
              "Jump to a small part of a long line")
        key(panel, kVK_DownArrow, modifiers: .option)
        await settle()
        check(shows("Quiet café today"), "Navigate to a match in another part")
        panel.makeFirstResponder(view)
        key(panel, kVK_ANSI_A, text: "a", modifiers: .command)
        view.copy(nil)
        check(board.string(forType: .string)?.utf8.elementsEqual(text.utf8) == true,
              "Select All copies the full original text")
        view.setSelectedRange(NSRange(location: 0, length: (view.string as NSString).length))
        view.copy(nil)
        check(board.string(forType: .string) == view.string, "Manual selection copies just the visible part")
    }

    private func isVisible(_ range: NSRange, in view: NSTextView) -> Bool {
        guard let layout = view.layoutManager, let container = view.textContainer else { return false }
        let glyphs = layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        let bounds = layout.boundingRect(forGlyphRange: glyphs, in: container)
            .offsetBy(dx: view.textContainerOrigin.x, dy: view.textContainerOrigin.y)
        return view.visibleRect.intersects(bounds)
    }

    func testMixedFormats(_ app: AppController) async {
        let panel = app.panel
        app.showPanel()
        defer { app.dismiss() }
        if let color = history.results.first(where: { $0.kind == .color }) {
            history.select(color.id)
            await settle()
            snapshot(panel, "color")
        }
        let title = NSAttributedString(string: "Proofs for review", attributes: [.font: NSFont.boldSystemFont(ofSize: 23)])
        guard let data = title.rtf(from: NSRange(location: 0, length: title.length), documentAttributes: [:]) else {
            check(false, "Generate rich text")
            return
        }
        let rich = Payload(items: [[Format(type: NSPasteboard.PasteboardType.rtf.rawValue, data: data)]])
        guard let note = history.add(Capture.describe(rich, source: .local)) else { check(false, "Add rich text"); return }
        history.select(note)
        await settle()
        guard let preview = panel.contentView.flatMap(previewText), !preview.string.isEmpty else {
            check(false, "Show a rich text preview")
            return
        }
        let font = preview.textStorage?.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
        check(preview.string == title.string && font?.pointSize == 23 && preview.usesAdaptiveColorMappingForDarkAppearance,
              "Preserve the rich text font and adapt colors for dark mode")
        snapshot(panel, "rich")
        let version = board.changeCount
        let beforeDetails = history.library
        if #available(macOS 14.4, *), let menu = app.itemActionsMenu() {
            let index = menu.indexOfItem(withTitle: "Show Details")
            check(index >= 0, "Item Actions offers details for a single clip")
            if index >= 0 { menu.performActionForItem(at: index) }
        } else {
            app.showPreview(note, details: true)
        }
        await settle()
        if let details = app.preview {
            snapshot(details, "item-details")
            check(details.contentView.flatMap(previewText) == nil && history.cursor == note,
                  "Open details without replacing the selected clip")
            key(panel, kVK_Escape)
            check(app.preview == nil && history.library == beforeDetails && board.changeCount == version,
                  "Closing details keeps History and the clipboard unchanged")
        } else { check(false, "Open item details") }

        app.resizeShelf(by: 4_000)
        let tall = panel.frame
        app.showPreview(note)
        await settle()
        if let window = app.preview {
            check(window.frame.minY > panel.frame.maxY, "A tall shelf leaves room for the preview")
            key(panel, kVK_ANSI_Equal, text: "=", modifiers: .command)
            key(panel, kVK_Escape)
            check(panel.frame == tall && app.preview == nil, "Closing a preview restores the saved shelf height")
        } else { check(false, "Preview on a tall shelf") }
        app.resizeShelf(by: 0)

        let paths = ["/tmp/Prints/First proof.pdf", "/tmp/Prints/Åland.pdf"]
        let files = Payload(items: paths.map { path in
            [Format(type: NSPasteboard.PasteboardType.fileURL.rawValue, data: Data(URL(fileURLWithPath: path).absoluteString.utf8))]
        })
        let image = NSImage(size: NSSize(width: 640, height: 110))
        image.lockFocus()
        NSColor.white.setFill()
        NSRect(origin: .zero, size: image.size).fill()
        NSString(string: "Orchid Garden").draw(at: NSPoint(x: 32, y: 20),
            withAttributes: [.foregroundColor: NSColor.black, .font: NSFont.systemFont(ofSize: 52)])
        image.unlockFocus()
        guard let bytes = image.tiffRepresentation, let group = history.add(Capture.describe(files, source: .local)) else {
            check(false, "Generate mixed formats")
            return
        }
        let picture = Payload(items: [[Format(type: NSPasteboard.PasteboardType.tiff.rawValue, data: bytes)]])
        guard let id = history.add(Capture.describe(picture, source: .local)) else { check(false, "Add image"); return }
        history.filter.query = "orchid"
        for _ in 0..<24 {
            if history.cursor == id { break }
            await settle()
        }
        await settle()
        guard let recognized = history.library.clips[id]?.recognizedText, history.cursor == id else {
            check(false, "Find image by recognized text")
            return
        }
        check(recognized.localizedStandardContains("orchid") &&
              history.library.clips[id].flatMap(history.cachedThumbnail(for:)) != nil,
              "List finds the indexed image and shows its thumbnail")
        snapshot(panel, "image-search")
        if let text = panel.contentView.flatMap(previewText) as? ClipTextView, text.string == recognized {
            let range = (recognized as NSString).range(of: "Garden", options: .caseInsensitive)
            let hit = (recognized as NSString).range(of: "Orchid", options: .caseInsensitive)
            check(hit.location != NSNotFound && text.layoutManager?.temporaryAttribute(
                .backgroundColor, atCharacterIndex: hit.location, effectiveRange: nil) != nil,
                "Highlight the search hit in recognized image text")
            panel.makeFirstResponder(text)
            key(panel, kVK_ANSI_A, text: "a", modifiers: .command)
            check(text.selectedRange() == NSRange(location: 0, length: recognized.utf16.count) &&
                  history.selected == [id], "Select all inside a focused image transcript")
            if range.location != NSNotFound {
                text.setSelectedRange(range)
                let saved = history.library
                text.copy(nil)
                history.poll(source: .local)
                check(board.string(forType: .string)?.lowercased() == "garden" && saved == history.library &&
                      board.types?.contains(.init("org.nspasteboard.TransientType")) == true,
                      "Copy one recognized word without adding a card or changing the image")
            } else { check(false, "Select a word in the image text") }
            panel.makeFirstResponder(nil)
        } else { check(false, "Search opens selectable text in an image preview") }
        history.filter = Filter()
        history.select(id)
        await settle()
        check(panel.contentView.flatMap(previewText) == nil, "Leave the OCR search to inspect the image")
        snapshot(panel, "image-preview")
        await testImageZoom(panel, id: id)
        history.indexImages = false
        app.rotate(id, .right)
        await settle()
        let turned = try? history.store.payload(id).imageData?.properties
        check(turned?[kCGImagePropertyPixelHeight] as? Int == bytes.properties?[kCGImagePropertyPixelWidth] as? Int &&
              history.library.clips[id]?.recognizedText == "" && history.cursor == id,
              "Rotate a loaded image and clear the old transcript")
        snapshot(panel, "image-rotated")
        key(panel, kVK_ANSI_Z, text: "z", modifiers: .command)
        await settle()
        check((try? history.store.payload(id)) == picture && history.library.clips[id]?.recognizedText == recognized,
              "Undo rotation restores the original file and recognized text")
        history.indexImages = true
        history.select(group, toggle: true)
        history.select(note, toggle: true)
        let before = history.library
        key(panel, kVK_Return, text: "\r", modifiers: .option)
        await settle()
        let expected = ([recognized] + paths + [title.string]).joined(separator: "\n")
        check(history.draft?.text == expected, "Combine recognized text, file paths and rich text in order")
        app.submitDraft(copyOnly: true)
        check(board.string(forType: .string) == expected && history.library == before && board.data(forType: .rtf) == nil,
              "Copy the mixed draft as plain text and leave the originals intact")
        await testImageEditor(app, id: id)
    }

    private func testImageEditor(_ app: AppController, id: UUID) async {
        defer { app.dismiss() }
        let before = history.library
        let version = board.changeCount
        await exerciseImageEditor(app, id: id) { window, editor in
            if let result = editor.result {
                self.check(result.image.width == Int(editor.draft.size.width / 2) &&
                           self.board.changeCount == version, "Review the cropped PNG before copying")
                self.snapshot(window, "image-result")
                self.key(window, kVK_ANSI_C, text: "c", modifiers: .command)
                return
            }
            guard editor.draft.edits.isEmpty else { editor.cancel(); return }
            self.key(window, kVK_ANSI_A, text: "a")
            self.key(window, kVK_ANSI_B, text: "b")
            self.key(window, kVK_ANSI_A, text: "a")
            let area = editor.draft.selection
            self.key(window, kVK_RightArrow)
            self.key(window, kVK_ANSI_Z, text: "z", modifiers: .command)
            self.check(editor.draft.selection == area, "Undo a keyboard cover adjustment")
            self.key(window, kVK_ANSI_Z, text: "z", modifiers: [.command, .shift])
            self.check(editor.draft.edits.crop != nil && area != nil &&
                       editor.draft.selection == area?.offsetBy(dx: 1, dy: 0), "Redo immediately after Undo")
            self.key(window, kVK_Space, text: " ")
        }
        history.poll(source: .local)
        check(board.changeCount != version && board.data(forType: .png) != nil && board.string(forType: .string) == nil &&
              history.library == before && !app.panel.isVisible, "Copy a cropped PNG without changing the saved image or transcript")

        let copied = board.changeCount
        history.notice = nil
        await exerciseImageEditor(app, id: id) { _, editor in
            guard self.history.library.clips[id] != nil else {
                self.check(false, "Close the editor when the original disappears")
                editor.cancel()
                return
            }
            self.history.change { $0.delete([id]) }
        }
        check(history.library.clips[id] == nil && history.notice != nil && board.changeCount == copied,
              "Discard the open image and keep the clipboard when the original disappears")
        if history.library.clips[id] == nil { history.undo() }
    }

    private func exerciseImageEditor(_ app: AppController, id: UUID,
                                     action: @escaping @MainActor @Sendable (NSWindow, ImageEditor) -> Void) async {
        app.showPanel()
        history.select(id)
        let deadline = Date().addingTimeInterval(6)
        let timer = Timer(timeInterval: 0.25, repeats: true) { _ in
            MainActor.assumeIsolated {
                guard let window = NSApp.modalWindow, let editor = window.delegate as? ImageEditor else { return }
                if editor.error != nil || Date() > deadline {
                    self.check(false, "Finish the image edit")
                    editor.cancel()
                    return
                }
                if editor.ready { action(window, editor) }
            }
        }
        RunLoop.main.add(timer, forMode: .modalPanel)
        defer { timer.invalidate() }
        key(app.panel, kVK_ANSI_E, text: "e", modifiers: .command)
        for _ in 0..<14 {
            await settle()
            if !app.dialogOpen { return }
        }
        check(false, "Dismiss the image editor")
        app.cancelPendingDecision()
    }

    private func testImageZoom(_ panel: NSPanel, id: UUID) async {
        guard let scroll = panel.contentView.flatMap(previewScroll), let document = scroll.documentView else {
            check(false, "Scrollable image preview")
            return
        }
        let frame = scroll.convert(scroll.bounds, to: nil)
        let point = NSPoint(x: frame.midX, y: frame.midY)
        let initial = document.frame.size
        click(panel, at: point, times: 2)
        await settle()
        // Fit leaves margins along one axis. Only the other axis must double.
        let enlarged = document.frame.width > initial.width * 1.8 || document.frame.height > initial.height * 1.8
        check(enlarged && history.selected == [id] && panel.isVisible,
              "Double-click enlarges the selected image without pasting")
        snapshot(panel, "image-zoom")
        click(panel, at: point, times: 2)
        await settle()
        check(abs(document.frame.width - initial.width) < 1 && abs(document.frame.height - initial.height) < 1,
              "Double-click again fits the image")
    }

    func testPDFPreview(_ app: AppController) async {
        let panel = app.panel
        let page = NSTextView(frame: NSRect(x: 0, y: 0, width: 440, height: 290))
        page.textContainerInset = NSSize(width: 20, height: 24)
        page.backgroundColor = .white
        page.string = "Print programme\n\nThe Lighthouse exhibition opens at noon."
        page.font = .systemFont(ofSize: 18)
        page.textColor = .black
        let data = page.dataWithPDF(inside: page.bounds)
        let payload = Payload(items: [[Format(type: NSPasteboard.PasteboardType.pdf.rawValue, data: data)]])
        let pdf = Capture.describe(payload, source: .local)
        guard let id = history.add(pdf) else { check(false, "Save PDF fixture"); return }
        app.showPanel()
        defer { app.dismiss(); history.indexPDFs = false }
        await settle()
        guard let view = panel.pdfPreview,
              let word = view.document?.findString("Lighthouse", withOptions: .caseInsensitive).first else {
            check(false, "Show selectable text on a PDF page")
            return
        }
        check(history.library.clips[id]?.recognizedText == "" && !history.indexPDFs,
              "Opening a PDF does not opt into indexing")
        // PDFKit draws the page in a separate layer that the view snapshot omits.
        let visible = word.pages.contains { view.visibleRect.intersects(view.convert(word.bounds(for: $0), from: $0)) }
        check(visible, "The first paragraph is visible when opening a PDF")
        view.currentSelection = word
        panel.makeFirstResponder(view)
        await settle()
        let original = history.library
        view.copy(nil)
        let version = board.changeCount
        check(board.string(forType: .string) == "Lighthouse" &&
              board.types?.contains(.init("org.nspasteboard.TransientType")) == true,
              "PDF context menu copies the selected text through CopyPaste")
        key(panel, kVK_ANSI_C, text: "c", modifiers: .command)
        history.poll(source: .local)
        check(board.changeCount != version && board.string(forType: .string) == "Lighthouse" &&
              history.library == original && !panel.isVisible, "Command C copies only the PDF selection")
        if panel.isVisible { app.dismiss() }
        history.indexPDFs = true
        history.add(pdf)
        app.showPanel()
        history.filter.query = "Lighthouse"
        for _ in 0..<12 {
            if history.cursor == id { break }
            await settle()
        }
        await settle()
        let found = panel.contentView.flatMap(previewText)
        check(history.results.map(\.id) == [id] && found?.string.contains("Lighthouse") == true &&
              (try? history.store.payload(id)) == payload, "Find indexed PDF text and preserve the original bytes")
        snapshot(panel, "pdf-search")
    }

    func testLinkPreview(_ app: AppController) async {
        let address = "https://museum.example.org/visit/tickets?day=Saturday&utm_source=mail&guests=2&time=10%3A30#entrance"
        let clean = "https://museum.example.org/visit/tickets?day=Saturday&guests=2&time=10%3A30#entrance"
        guard let id = history.add(.text(address)) else { check(false, "Prepare a web address"); return }
        let saved = history.library
        let version = board.changeCount
        app.showPanel()
        defer { app.dismiss() }
        app.showPreview(id)
        await settle()
        guard let preview = app.preview else { check(false, "Show link preview"); return }
        check(preview.textPreview?.string == address && board.changeCount == version,
              "Link preview keeps the original address selectable")
        snapshot(preview, "link-preview")
        click(preview, at: NSPoint(x: preview.frame.width - 80, y: 64), times: 1)
        await settle()
        history.poll(source: .local)
        check(board.string(forType: .string) == clean && history.library == saved && !app.panel.isVisible,
              "Copy Clean Link preserves escapes, fragments and the saved item")
    }

    func testFilePreview(_ app: AppController) async {
        let file = folder.appendingPathComponent("Exhibition notes.txt")
        let moved = folder.appendingPathComponent("First draft.txt")
        do {
            try "Orchid Garden\nSaturday at noon".write(to: moved, atomically: true, encoding: .utf8)
            try FileManager.default.moveItem(at: moved, to: file)
        } catch { check(false, "Create a file preview fixture"); return }
        let payload = Payload(items: [file, moved].map {
            [Format(type: NSPasteboard.PasteboardType.fileURL.rawValue, data: Data($0.absoluteString.utf8))]
        })
        guard let id = history.add(Capture.describe(payload, source: .local)) else {
            check(false, "Save a file group")
            return
        }
        let panel = app.panel
        let version = board.changeCount
        app.showPanel()
        defer { app.dismiss() }
        await settle()
        snapshot(panel, "file-group")
        check(history.cursor == id && quickLook(in: panel.contentView) == nil,
              "List a file group without opening the files")
        app.showPreview(id, file: folder.appendingPathComponent("Unrelated.txt"))
        check(app.preview == nil && history.notice != nil, "Only preview a file from the selected group")
        history.notice = nil
        guard let list = panel.contentView.flatMap(previewScroll) else {
            check(false, "Scrollable file group")
            return
        }
        let frame = list.convert(list.bounds, to: nil)
        click(panel, at: NSPoint(x: frame.maxX - 21, y: frame.maxY - 25), times: 1)
        await settle()
        guard let preview = app.preview else { check(false, "Open Quick Look from a file row"); return }
        let item = quickLook(in: preview.contentView)?.previewItem as? NSURL
        check(item == file as NSURL, "Quick Look receives only the explicitly requested file")
        await settle()
        snapshot(preview, "quick-look")
        key(panel, kVK_DownArrow)
        await settle()
        history.select(id)
        await settle()
        check(quickLook(in: preview.contentView) == nil, "Returning to the file card leaves Quick Look closed")
        app.showPreview(id, file: moved)
        await settle()
        check(app.preview != nil && quickLook(in: app.preview?.contentView) == nil, "Handle a file that has moved")
        if let preview = app.preview { snapshot(preview, "moved-file") }
        key(panel, kVK_Escape)
        check(app.preview == nil && panel.isVisible && board.changeCount == version &&
              (try? history.store.payload(id)) == payload, "Preview leaves file references and clipboard unchanged")
        click(panel, at: NSPoint(x: frame.minX + 80, y: frame.minY - 18), times: 1)
        await settle()
        guard let paths = panel.contentView.flatMap(previewText) as? ClipTextView else {
            check(false, "Switch file preview to Paths")
            return
        }
        check(paths.string == [file.path, moved.path].joined(separator: "\n"), "Paths follow the file group order")
        let name = (paths.string as NSString).range(of: file.lastPathComponent)
        guard name.location != NSNotFound else { check(false, "Select a file name"); return }
        panel.makeFirstResponder(paths)
        paths.setSelectedRange(name)
        key(panel, kVK_ANSI_C, text: "c", modifiers: .command)
        history.poll(source: .local)
        check(board.string(forType: .string) == file.lastPathComponent && !panel.isVisible &&
              board.types?.contains(.init("org.nspasteboard.TransientType")) == true &&
              history.library.clips[id]?.kind == .file, "Copy one part of a path without recapturing it")
        await settle()
        check(paths.window == nil && app.search == nil, "Dismissal releases the file preview and search field")
        app.showPanel()
        await settle()
        check(app.search?.window === panel && panel.contentView.flatMap(previewScroll) != nil,
              "Reopening creates a fresh file preview")
    }

    private func previewScroll(in view: NSView) -> NSScrollView? {
        if let scroll = view as? NSScrollView, let window = scroll.window {
            let frame = scroll.convert(scroll.bounds, to: nil)
            if frame.midX > window.frame.width * 0.6 && frame.height > 100 { return scroll }
        }
        for child in view.subviews {
            if let scroll = previewScroll(in: child) { return scroll }
        }
        return nil
    }

    private func quickLook(in view: NSView?) -> QLPreviewView? {
        if let quickLook = view as? QLPreviewView { return quickLook }
        for child in view?.subviews ?? [] {
            if let quickLook = quickLook(in: child) { return quickLook }
        }
        return nil
    }
}
#endif

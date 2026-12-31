#if DEBUG
import AppKit
import Carbon
import SwiftUI

extension SmokeTest {
    // Never let a failed check fall back to the user's real clipboard.
    private final class TestFieldEditor: NSTextView {
        override func copy(_ sender: Any?) {}
        override func cut(_ sender: Any?) {}
    }

    @MainActor private final class FieldDelegate: NSObject, NSWindowDelegate {
        let editor = TestFieldEditor()
        func windowWillReturnFieldEditor(_ sender: NSWindow, to client: Any?) -> Any? { editor }
    }

    func testFieldCopies(_ app: AppController) async {
        let panel = app.panel
        let library = history.library
        app.showPanel()
        await settle()
        let delegate = FieldDelegate()
        let field = delegate.editor
        field.isFieldEditor = true
        panel.delegate = delegate
        defer {
            panel.makeFirstResponder(nil)
            panel.delegate = app
            app.dismiss()
        }
        panel.makeFirstResponder(app.search)
        guard panel.firstResponder === field else { check(false, "Focus the test search field"); return }
        field.selectAll(nil)
        field.insertText("Draft 🌐 value", replacementRange: field.selectedRange())
        field.setSelectedRange(NSRange(location: 6, length: 2))
        key(panel, kVK_ANSI_C, text: "c", modifiers: .command)
        check(board.string(forType: .string) == "🌐" && board.types?.contains(.init("org.nspasteboard.TransientType")) == true,
              "Copy only the selected search text with the transient marker")
        let incoming = NSPasteboardItem()
        incoming.setString("Changed", forType: .string)
        incoming.setData(Data(), forType: .init("org.nspasteboard.ConcealedType"))
        board.clearContents()
        board.writeObjects([incoming])
        key(panel, kVK_ANSI_X, text: "x", modifiers: .command)
        check(field.string == "Draft 🌐 value" && board.string(forType: .string) == "Changed",
              "A failed Cut keeps the field and the incoming copy")
        history.poll(source: .local)
        NSApp.sendAction(#selector(NSText.cut(_:)), to: field, from: NSMenuItem())
        check(history.filter.query == "Draft  value" && board.string(forType: .string) == "🌐",
              "Cut from the field menu uses the same clipboard")
        key(panel, kVK_ANSI_Z, text: "z", modifiers: .command)
        history.poll(source: .local)
        check(field.string == "Draft 🌐 value" && history.library == library,
              "Undo only the cut and keep field values out of History")
    }

    func testKeySafety(_ app: AppController) {
        app.showPanel()
        defer { app.dismiss() }
        let panel = app.panel
        let original = history.library
        let version = board.changeCount
        func press(_ code: Int, _ text: String = "", _ flags: NSEvent.ModifierFlags = [],
                   repeating: Bool = false, inWindow: Bool = true) {
            guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                                              timestamp: ProcessInfo.processInfo.systemUptime,
                                              windowNumber: inWindow ? panel.windowNumber : 0, context: nil,
                                              characters: text, charactersIgnoringModifiers: text,
                                              isARepeat: repeating, keyCode: UInt16(code)) else {
                check(false, "Create key event")
                return
            }
            _ = app.keyDown(event)
        }
        press(kVK_RightArrow, repeating: true)
        check(history.cursor == history.results[1].id, "Holding an arrow still navigates")
        let deleteCases: [(String, Int, NSEvent.ModifierFlags, Bool, Bool)] = [
            ("repeated", kVK_Delete, [], true, true),
            ("Control", kVK_ForwardDelete, .control, false, true),
            ("Option", kVK_Delete, .option, false, true),
            ("windowless", kVK_Delete, [], false, false)
        ]
        for (label, code, flags, repeating, window) in deleteCases {
            press(code, "", flags, repeating: repeating, inWindow: window)
            check(history.library == original, "Ignore \(label) Delete")
            if history.library != original { history.undo() }
        }
        history.filter.pinnedOnly = true
        let cancel = inDialog {
            if let dialog = NSApp.modalWindow { self.snapshot(dialog, "delete-pinned") }
            NSApp.stopModal(withCode: .alertSecondButtonReturn)
        }
        press(kVK_Delete)
        check(!cancel.isValid && history.library == original && board.changeCount == version,
              "Cancel Delete in a pinned search before it can remove a project item")
        cancel.invalidate()
        if history.library != original { history.undo() }
        let pin = history.cursor
        let keep = inDialog { NSApp.stopModal(withCode: .alertFirstButtonReturn) }
        press(kVK_Delete)
        keep.invalidate()
        check(pin.flatMap { history.library.clips[$0]?.inHistory } == false &&
              history.library.projects == original.projects && history.cursor == pin,
              "Remove from History keeps the pin in search and in its projects")
        if history.library != original { history.undo() }
        history.show(nil)
        press(kVK_ANSI_T, "t", [.command, .option])
        check(!history.paused, "Additional modifiers do not pause history")
        history.paused = false
        press(kVK_ANSI_T, "t", .command)
        press(kVK_ANSI_T, "t", .command, repeating: true)
        check(history.paused, "Holding Command T toggles pause just once")
        history.paused = false
        press(kVK_Return, "\r", .control)
        check(panel.isVisible && board.changeCount == version, "Control Return does not paste")
        press(kVK_Return, "\r", .command, repeating: true)
        check(history.stack.entries.isEmpty, "Held Command-Return does not add another selection")
        if !panel.isVisible { app.showPanel() }
        app.showPasteSpecial(history.selected)
        let draft = history.draft
        draft?.text = "Temporary example"
        press(kVK_ANSI_S, "s", [.command, .option])
        check(draft != nil && history.draft === draft && history.library == original,
              "An extra modifier cannot save a draft")
        press(kVK_ANSI_F, "f", .command)
        press(kVK_ANSI_F, "f", .command, repeating: true)
        check(draft?.finder.visible == true, "Holding Command F keeps the draft finder open")
        press(kVK_Return, "\r", .command, repeating: true)
        check(history.draft === draft && panel.isVisible && board.changeCount == version,
              "Repeated Command Return does not submit the draft")
    }

    func testShelfShortcuts(_ app: AppController) async {
        let panel = app.panel
        let saved = history.bindings
        let layout = history.layout
        defer {
            app.preferences?.close()
            app.dismiss()
            history.bindings = saved
            history.layout = layout
        }
        app.showSettings(.shortcuts)
        await settle()
        guard let window = app.preferences else { check(false, "Open shortcut settings"); return }
        history.recordingShortcut = .toggleList
        key(window, kVK_ANSI_C, text: "c", modifiers: .command)
        check(history.shortcutError != nil && history.bindings == saved, "Keep Copy available when recording shelf keys")
        key(window, kVK_ANSI_K, text: "k", modifiers: [.control, .option, .command])
        let custom = history.bindings[.toggleList]
        check(custom.key == kVK_ANSI_K && KeyBindings.load(from: history.defaults).active(.toggleList) == custom,
              "Save the replacement shelf shortcut")
        let otherApp = Shortcuts()
        check(otherApp.register(.next, custom), "Shelf keys stay available to other applications")
        otherApp.remove(.next)
        window.close()
        history.layout = .cards
        app.showPanel()
        await settle()
        key(panel, kVK_ANSI_L, text: "l", modifiers: .command)
        check(history.layout == .cards, "The old list shortcut stops working immediately")
        key(panel, kVK_ANSI_K, text: "k", modifiers: [.control, .option, .command])
        check(history.layout == .list, "A custom shelf shortcut switches layouts")
        let pin = KeyChord(key: kVK_ANSI_J, modifiers: cmdKey, character: "J")
        app.setShortcut(.pin, to: pin)
        key(panel, kVK_ANSI_J, text: "j", modifiers: .command)
        check(history.projectPicker?.mode == .pin, "Open the project picker with a custom pin shortcut")
        key(panel, kVK_ANSI_P, text: "p", modifiers: .command)
        key(panel, kVK_ANSI_J, text: "j", modifiers: .command)
        check(history.projectPicker?.mode == .pin, "Use the same shortcut to change the picker mode")
        app.closeProjects()
        app.setShortcut(.pin, to: nil)
        key(panel, kVK_ANSI_J, text: "j", modifiers: .command)
        check(history.projectPicker == nil, "Disabling a shelf shortcut releases its key")
        app.showPasteSpecial(history.selected)
        key(panel, kVK_ANSI_K, text: "k", modifiers: [.control, .option, .command])
        check(history.draft != nil && history.layout == .list, "Keep shelf shortcuts out of Paste Special")
    }

    func testItemActions(_ app: AppController) async {
        guard #available(macOS 14.4, *) else { return }
        app.showPanel()
        defer { app.dismiss() }
        await settle()
        let before = history.library
        guard let color = history.results.first(where: { $0.kind == .color }) else {
            check(false, "Select a color for item actions")
            return
        }
        history.select(color.id)
        history.move(-1, extend: false)
        history.move(1, extend: true)
        let group = app.itemActionsMenu()
        check(history.cursor == color.id && history.selection.count == 2 && group?.item(withTitle: "Projects") != nil &&
              group?.item(withTitle: "Copy as RGB") == nil, "Offer only group actions for a range")
        if let group, let index = group.items.firstIndex(where: { $0.title.hasPrefix("Add to Stack and Search Again") }) {
            group.performActionForItem(at: index)
            await settle()
            check(history.stack.ids == history.selected && history.stack.ids.count == 2,
                  "Add the whole range in shelf order from the item menu")
            check(app.search?.currentEditor() != nil, "Focus search after adding a range")
            history.stack.undo()
            check(history.stack.ids.isEmpty, "Undo one shelf addition as a group")
            app.endStack()
        } else { check(false, "Offer to keep searching after adding a range") }
        history.select(color.id)
        guard let menu = app.itemActionsMenu(), let index = menu.items.firstIndex(where: { $0.title == "Copy as RGB" }) else {
            check(false, "Offer the selected color in RGB")
            return
        }
        menu.performActionForItem(at: index)
        await settle()
        check(!app.panel.isVisible && board.string(forType: .string) == "rgb(255, 178, 93)" && history.library == before,
              "Use a color action without changing history")
    }

    func testPasteFormats(_ app: AppController) async {
        guard #available(macOS 14.4, *) else { return }
        let destination = Source(name: "Mail", bundleID: "test.mail")
        let root = NSHostingMenu(rootView: AppFormatMenu(title: "Text Format in Mail", destination: destination, history: history))
        guard let choices = root.item(withTitle: "Text Format in Mail")?.submenu,
              let index = choices.items.firstIndex(where: { $0.title == "Plain Text" }) else {
            check(false, "Offer an app-specific text format")
            return
        }
        choices.performActionForItem(at: index)
        await settle()
        check(history.usesPlainText(in: destination) && !history.plainByDefault, "Set plain text for one destination")
        history.setPasteFormat(.automatic, for: destination)
        let text = NSAttributedString(string: "Two tickets", attributes: [.font: NSFont.boldSystemFont(ofSize: 16)])
        guard let capture = try? Capture.editedText(text, rich: true), let id = history.add(capture) else {
            check(false, "Prepare a formatted item")
            return
        }
        history.plainByDefault = true
        defer { history.plainByDefault = false; app.dismiss() }
        app.showPanel()
        history.select(id)
        guard let actions = app.itemActionsMenu(),
              let formatted = actions.items.firstIndex(where: { $0.title == "Paste with Formatting" }) else {
            check(false, "Offer to paste once with formatting")
            return
        }
        actions.performActionForItem(at: formatted)
        await settle()
        check(board.data(forType: .rtf) != nil && board.string(forType: .string) == text.string,
              "Use the original formatting for one paste")
        app.showPanel()
        key(app.panel, kVK_Return, text: "\r")
        check(board.data(forType: .rtf) == nil && board.string(forType: .string) == text.string,
              "Return still uses the default format")
    }

    func testQuickSearch(_ app: AppController) async {
        let panel = app.panel
        let passage = String(repeating: "Garden notes. ", count: 160_000)
        history.add(.text(passage))
        history.add(.text("Magnolia by the gate"))
        history.add(.text("Magnolia in bloom"))
        history.add(.text("Newest item"))
        history.layout = .cards
        app.showPanel()
        defer { app.dismiss() }
        await settle()
        func search(_ text: String) {
            panel.makeFirstResponder(app.search)
            guard let editor = app.search?.currentEditor() as? NSTextView else {
                check(false, "Focus live search")
                return
            }
            editor.insertText(text, replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
        }
        let version = board.changeCount
        search("app:CopyPaste type:text magnolia")
        await settle()
        check(history.results.map(\.text) == ["Magnolia in bloom", "Magnolia by the gate"] && board.changeCount == version,
              "Find text by app and type without touching the clipboard")
        snapshot(panel, "typed-search")
        search("magnolia")
        key(panel, kVK_ANSI_9, text: "9", modifiers: .command)
        check(panel.isVisible && !history.isSearching && history.results.count == 2 && board.changeCount == version,
              "An unavailable number shows all matches without pasting the first")
        search("type:text magnolia")
        let incoming = NSPasteboardItem()
        incoming.setString("Changed during search", forType: .string)
        incoming.setData(Data(), forType: .init("org.nspasteboard.ConcealedType"))
        board.clearContents()
        board.writeObjects([incoming])
        key(panel, kVK_Return, text: "\r")
        history.poll(source: .local)
        await settle()
        check(panel.isVisible && !history.isSearching && history.results.count == 2 &&
              board.string(forType: .string) == "Changed during search",
              "A failed quick paste preserves the incoming copy and finishes the full search")
        let updatedVersion = board.changeCount
        search("garden")
        search("magnolia")
        check(history.isSearching && history.selected.isEmpty && board.changeCount == updatedVersion,
              "Changing a long search clears the previous selection")
        key(panel, kVK_ANSI_2, text: "2", modifiers: .command)
        check(!panel.isVisible && board.string(forType: .string) == "Magnolia by the gate",
              "Immediate quick paste uses the latest search")
        check(history.filter == Filter() && !history.isSearching, "A dismissed shelf stops searching new copies")
        app.showPanel()
        await settle()
        search("app:CopyPaste type:text \"in bloom\"")
        key(panel, kVK_Return, text: "\r")
        check(!panel.isVisible && board.string(forType: .string) == "Magnolia in bloom",
              "Immediate Return uses the latest phrase and typed filters")
        app.showPanel()
        await settle()
        search("garden")
        key(panel, kVK_Escape)
        await settle()
        check(panel.isVisible && !history.isSearching && history.filter == Filter() &&
              history.results.first?.text == "Magnolia in bloom", "Escape prevents stale results after clearing search")

        guard let id = history.cursor else { check(false, "Select a search result"); return }
        app.resizeShelf(by: 4_000)
        let tall = panel.frame
        app.showPreview(id)
        await settle()
        search("garden")
        await settle()
        check(app.preview?.isVisible == true && history.results.first?.text == passage,
              "Keep the preview open while changing a long search")
        search("missing from this garden")
        await settle()
        snapshot(panel, "empty-search")
        check(history.cursor == nil && app.preview == nil && panel.frame == tall && app.search?.currentEditor() != nil,
              "An empty search closes the preview, restores the shelf and keeps search focus")
        key(panel, kVK_Escape)
        check(history.filter == Filter() && panel.isVisible, "One Escape clears the empty search")
        app.resizeShelf(by: 0)

        let before = board.changeCount
        search("no magnolias here")
        app.handleShortcut(.stack)
        check(panel.isVisible && !history.isSearching && history.stack.entries.isEmpty && board.changeCount == before,
              "Adding an empty search to the stack leaves the shelf open")
        search("gate")
        app.handleShortcut(.stack)
        let queued = history.stack.entries.compactMap { history.library.clips[$0.clipID]?.text }
        check(!panel.isVisible && queued == ["Magnolia by the gate"] && board.changeCount == before,
              "The stack shortcut takes the latest search result immediately")
        app.endStack()

        app.showPanel()
        await settle()
        search("magnolia")
        key(panel, kVK_Tab)
        key(panel, kVK_RightArrow)
        check(history.cursor == history.results.last?.id && history.results.count == 2,
              "Tab and Right Arrow move through the latest search")
        search("magnolia by")
        search("magnolia")
        key(panel, kVK_Tab)
        key(panel, kVK_ANSI_A, text: "a", modifiers: .command)
        check(history.selected.count == 2, "Select All after leaving search uses the latest matches")
        search("bloom")
        key(panel, kVK_ANSI_C, text: "c", modifiers: [.command, .shift])
        let local = history.stack.entries.compactMap { history.library.clips[$0.clipID]?.text }
        check(!panel.isVisible && local == ["Magnolia in bloom"] && board.changeCount == before,
              "The shelf handles the stack key while search has focus")
        app.endStack()

        app.showPanel()
        await settle()
        search("bloom")
        key(panel, kVK_Return, text: "\r", modifiers: .command)
        await settle()
        guard let field = app.search?.currentEditor() as? NSTextView else {
            check(false, "Keep search focused after adding to the stack")
            return
        }
        check(panel.isVisible && app.stackPanel?.isVisible != true && history.stack.ids == history.selected &&
              field.selectedRange() == NSRange(location: 0, length: 5),
              "Command-Return stacks the latest result and selects the query for replacement")
        field.insertText("gate", replacementRange: field.selectedRange())
        key(panel, kVK_ANSI_KeypadEnter, text: "\r", modifiers: .command)
        await settle()
        let both = history.stack.ids.compactMap { history.library.clips[$0]?.text }
        check(history.filter.query == "gate" && both == ["Magnolia in bloom", "Magnolia by the gate"] &&
              board.changeCount == before, "Build one stack across two searches without copying or closing")
        snapshot(panel, "stack-search")
        search("absent")
        key(panel, kVK_Return, text: "\r", modifiers: .command)
        check(history.stack.ids.count == 2 && panel.isVisible, "Do not add an empty result")
        app.showStack()
        check(!panel.isVisible && app.stackPanel?.isVisible == true && history.stack.ids.count == 2,
              "Show the assembled stack at the destination")
        app.endStack()
    }
}
#endif

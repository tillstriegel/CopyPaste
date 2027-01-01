#if DEBUG
import AppKit
import Carbon

extension SmokeTest {
    func testShelf(_ app: AppController) async {
        let panel = app.panel
        testHotKey(app)
        if !panel.isVisible { app.showPanel() }
        await settle()
        print("Shelf frame", panel.frame, "key", panel.isKeyWindow)
        check(panel.isVisible && panel.isKeyWindow, "Panel takes key focus")
        check(panel.frame.height == 334, "Regular layout")
        snapshot(panel, "shelf")
        await testResize(app)
        key(panel, kVK_ANSI_Equal, text: "=", modifiers: .command)
        check(panel.frame.height == 374, "Enlarge cards from the keyboard")
        key(panel, kVK_ANSI_L, text: "l", modifiers: .command)
        await settle()
        check(history.defaults.double(forKey: "listHeight") == 0 && panel.frame.height != 374, "List has its own saved height")
        key(panel, kVK_ANSI_L, text: "l", modifiers: .command)
        await settle()
        check(panel.frame.height == 374, "Return to a resized card layout")
        key(panel, kVK_ANSI_0, text: "0", modifiers: .command)
        check(panel.frame.height == 334, "Reset card size from the keyboard")
        await testDrag(app)
        await testUndo(panel)
        await testProjectPicker(app)
        key(panel, kVK_RightArrow)
        check(history.cursor == history.results[1].id, "Right arrow selects the next item")
        let selectedClip = history.results[1]
        key(panel, kVK_Return, text: "\r")
        check(!panel.isVisible && board.string(forType: .string) == selectedClip.text, "Return outputs selection")
        app.showPanel()
        check(history.cursor == selectedClip.id && history.results.first?.id == selectedClip.id, "Reopen on pasted item")
        await settle()
        key(panel, kVK_ANSI_S, text: "s")
        key(panel, kVK_ANSI_W, text: "w")
        await settle()
        check(history.filter.query == "sw" && history.results.count == 1, "Type to search")
        testFilters(app)
        key(panel, kVK_Escape)
        await settle()
        print("After Escape: visible", panel.isVisible, "key", panel.isKeyWindow, "results", history.results.count,
              "search length", history.filter.query.count)
        check(panel.isVisible && history.results.count == 7, "Escape clears search first")
        if !panel.isVisible || history.results.count != 7 { app.showPanel(); await settle() }
        key(panel, kVK_RightArrow, modifiers: .command)
        await settle()
        check(history.results.count == 4, "Switch projects")
        key(panel, kVK_LeftArrow, modifiers: .command)
        await settle()
        click(panel, at: NSPoint(x: 350, y: 132), times: 1)
        await settle()
        check(history.cursor == history.results[1].id, "Click selects second card")
        let clicked = history.results[2]
        click(panel, at: NSPoint(x: 615, y: 132), times: 2)
        await settle()
        check(!panel.isVisible && board.string(forType: .string) == clicked.text, "Double-click outputs clicked card")
        check(history.results.first?.id == clicked.id, "Double-click promotes clicked card")
        app.showPanel()
        history.layout = .compact
        await settle()
        snapshot(panel, "compact")
        check(panel.frame.height == 224, "Compact layout")
        await testResize(app)
        createProject(app)
        await settle()
        check(panel.isVisible && panel.isKeyWindow, "Restore shelf focus after project creation")
        if let project = history.library.projects.last {
            let selected = history.selected
            history.change { $0.pin(selected, to: project.id) }
            check(history.results.first?.id == clicked.id, "Pinned text available in the project")
        }
        key(panel, kVK_Space, text: " ")
        await settle()
        check(app.preview?.isVisible == true, "Space opens preview")
        if let preview = app.preview { snapshot(preview, "preview") }
        key(panel, kVK_Escape)
        check(panel.isVisible && app.preview == nil, "Escape leaves preview")
        history.show(nil)
        let quick = history.results[1]
        key(panel, kVK_ANSI_2, text: "2", modifiers: .command)
        check(!panel.isVisible && board.string(forType: .string) == quick.text, "Quick paste second item")
        check(history.results.first?.id == quick.id, "Quick paste promotes second item")
        await testList(app)
        await testPasteSpecial(app)
        await testStack(app)
        app.checkShortcuts()
        print("Shortcut status:", history.shortcutWarning ?? "both available")
        app.dismiss()
        if DirectPaste.enabled {
            await testReceiver(app, mode: .single)
            await testReceiver(app, mode: .special)
            await testReceiver(app, mode: .stack)
        } else {
            print("SKIP cross-process event test: no Accessibility permission")
        }
        app.showPanel()
        history.layout = .cards
        history.show(history.library.projects[1].id)
        await settle()
        snapshot(panel, "empty-project")
        app.dismiss()
        await testNarrowShelf(app)
    }

    private func testHotKey(_ app: AppController) {
        let registration = Shortcuts()
        registration.action = { if $0 == .panel { app.toggle() } }
        var event: EventRef?
        var key = EventHotKeyID(signature: 0x43505950, id: Shortcut.panel.rawValue)
        guard CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kEventHotKeyPressed), GetCurrentEventTime(),
                          0, &event) == noErr, let event else {
            check(false, "Create hotkey event")
            return
        }
        defer { ReleaseEvent(event) }
        let status = SetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                       MemoryLayout<EventHotKeyID>.size, &key)
        let handled = SendEventToEventTarget(event, GetApplicationEventTarget())
        check(status == noErr && handled == noErr && app.panel.isVisible, "Carbon shortcut event opens the shelf")
        withExtendedLifetime(registration) {}
    }

    func testFilters(_ app: AppController) {
        let query = history.filter.query
        let before = board.changeCount
        func choose(_ title: String, in section: String? = nil) {
            let menu = app.filterMenu()
            let options = section.flatMap { menu.item(withTitle: $0)?.submenu } ?? menu
            guard let item = options.item(withTitle: title) else { check(false, "Find filter \(title)"); return }
            options.performActionForItem(at: options.index(of: item))
        }
        choose("Terminal", in: "Application")
        choose("Last 7 days", in: "Copied")
        choose("Text", in: "Type")
        choose("Pinned Only")
        check(history.filter.source?.bundleID == "com.apple.Terminal" && history.filter.period == .recent(7) &&
              history.filter.kind == .text && history.filter.pinnedOnly && history.results.count == 1,
              "Use app, date, type and pinned filters together with the search text")
        choose("Terminal", in: "Application")
        check(history.filter.source == nil && history.filter.period == .recent(7) && history.filter.query == query,
              "Choosing a checked filter removes only that filter")
        let earlier = Date().addingTimeInterval(-3 * 86400)
        history.filter.period = CopyPeriod.including(earlier, through: Date())
        let current = history.filter
        let timer = inDialog {
            self.check(app.dialogOpen && NSApp.modalWindow?.defaultButtonCell?.title == "Apply",
                       "Show the copy date dialog from the filter menu")
            NSApp.stopModal(withCode: .alertFirstButtonReturn)
        }
        choose("Choose Dates…", in: "Copied")
        timer.invalidate()
        check(history.filter == current && history.results.count == 1, "Keep both dates and the other filters")
        choose("Yesterday", in: "Copied")
        let yesterday = history.filter.period
        choose("Today", in: "Copied")
        check(yesterday != nil && history.filter.period != yesterday, "Today and Yesterday select different days")
        choose("Templates Only")
        check(history.filter.templatesOnly && history.results.isEmpty, "Exclude ordinary text when looking for templates")
        choose("Clear Filters")
        check(history.filter == Filter(query: query) && history.results.count == 1 && board.changeCount == before,
              "Clear Filters keeps the search and clipboard")
    }

    private func testDrag(_ app: AppController) async {
        let panel = app.panel
        let original = history.selected
        history.move(1, extend: true)
        let ids = history.selected
        var moving: [UUID] = []
        var text: String?
        // Inspect the native writers without starting a system drag into another user's window.
        app.drag.inspect = { selection, items in
            moving = selection
            text = (items.first?.item as? NSPasteboardItem)?.string(forType: .string)
        }
        defer { app.drag.inspect = nil }
        for (index, type) in [NSEvent.EventType.leftMouseDown, .leftMouseDragged, .leftMouseDragged, .leftMouseUp].enumerated() {
            let point = NSPoint(x: 125 + 20 * index, y: 132)
            if let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                                              timestamp: ProcessInfo.processInfo.systemUptime,
                                              windowNumber: panel.windowNumber, context: nil,
                                              eventNumber: index, clickCount: 1, pressure: 1) {
                NSApp.postEvent(event, atStart: false)
            }
        }
        await settle()
        check(moving == ids && moving.count == 2 && text == ids.compactMap { history.library.clips[$0]?.text }.joined(separator: "\n"),
              "Dragging a selected card uses the whole selection in shelf order")
        check(history.selected == ids && panel.isVisible, "A drag does not collapse the selection or trigger a paste")
        if let id = original.first { history.select(id) }
    }

    private func testUndo(_ panel: NSPanel) async {
        history.show(nil)
        let version = board.changeCount
        let original = history.library
        key(panel, kVK_RightArrow, modifiers: .shift)
        let deleted = history.selected
        let payloads = deleted.map { try? history.store.payload($0) }
        let confirm = inDialog {
            NSApp.stopModal(withCode: .alertThirdButtonReturn)
        }
        key(panel, kVK_Delete)
        check(!confirm.isValid, "Ask before deleting a selection that includes a pin")
        confirm.invalidate()
        await settle()
        check(deleted.count == 2 && history.canUndoDelete && deleted.allSatisfy { history.library.clips[$0] == nil },
              "Delete removes both cards and offers Undo Delete")
        snapshot(panel, "undo-delete")
        key(panel, kVK_ANSI_Z, text: "z", modifiers: .command)
        check(history.library == original && history.selected == deleted &&
              deleted.map { try? history.store.payload($0) } == payloads && !history.canUndoDelete && history.canRedo,
              "Undo restores the selection, its data and the original pin order")
        key(panel, kVK_ANSI_Z, text: "z", modifiers: [.command, .shift])
        check(history.canUndoDelete && !history.canRedo && deleted.allSatisfy { history.library.clips[$0] == nil },
              "Shift Command Z repeats the deletion")
        key(panel, kVK_ANSI_Z, text: "z", modifiers: .command)
        check((try? history.store.load()) == original && board.changeCount == version,
              "Restoring from the keyboard changes only the library")
        history.show(nil)
        await settle()
    }

    private func testList(_ app: AppController) async {
        let panel = app.panel
        let agenda = """
        Summer exhibition  ·  Opening day

        09:30    Meet at the studio
        10:00    Hang the prints in the west gallery
        12:30    Lunch in the courtyard
        14:00    Walk through the show with the artists

        The doors open at 18:00. Leave two copies of the catalogue at the front desk.
        """
        var note = Capture.text(agenda).clip
        note.source = Source(name: "Notes", bundleID: "com.apple.Notes")
        history.add(Capture(clip: note, payload: Capture.text(agenda).payload))
        app.showPanel()
        key(panel, kVK_ANSI_L, text: "l", modifiers: .command)
        await settle()
        check(history.layout == .list && panel.frame.height > 334, "Switch from compact to list view")
        check(panel.contentView.flatMap(previewText)?.string == agenda, "List renders its preview immediately")
        snapshot(panel, "list")
        key(panel, kVK_ANSI_E, text: "exhibition")
        await settle()
        check(history.results.count == 2 && history.cursor == history.results.first?.id, "List search selects first match")
        snapshot(panel, "list-search")
        key(panel, kVK_DownArrow)
        check(history.cursor == history.results.last?.id && app.search?.currentEditor() != nil, "Browse results while typing")
        await settle()
        check(panel.contentView.flatMap(previewText)?.string == "Summer exhibition", "Preview follows selection")
        key(panel, kVK_UpArrow, modifiers: .shift)
        check(history.selected.count == 2, "Extend a list selection while searching")
        key(panel, kVK_ANSI_2, text: "2", modifiers: .command)
        check(!panel.isVisible && board.string(forType: .string) == "Summer exhibition", "Quick paste while typing")
        app.showPanel()
        await testResize(app)
        key(panel, kVK_ANSI_L, text: "l", modifiers: .command)
        await settle()
        check(history.layout == .compact && panel.frame.height == 224, "Toggle back to prior card size")
        app.dismiss()
    }

    private func testResize(_ app: AppController) async {
        let panel = app.panel
        let original = panel.frame
        let layout = history.activeLayout
        let height: CGFloat = layout == .compact ? 296 : (original.height > 420 ? 396 : 410)
        if layout != .compact {
            history.move(history.results.count, extend: false)
            await settle()
        }
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseDragged, .leftMouseUp] {
            let point = NSPoint(x: original.width / 2, y: (type == .leftMouseDown ? original.height : height) - 7)
            if let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                                               timestamp: ProcessInfo.processInfo.systemUptime,
                                               windowNumber: panel.windowNumber, context: nil,
                                               eventNumber: 1, clickCount: 1, pressure: 1) {
                NSApp.postEvent(event, atStart: false)
            }
        }
        await settle()
        check(panel.frame.height == height && panel.frame.minY == original.minY, "Resize \(layout.rawValue) above the dock")
        snapshot(panel, "resized-\(layout.rawValue.lowercased())")
        if layout != .compact {
            let visible = panel.contentView.map { endOfResultsVisible(in: $0, layout: layout) } == true
            check(history.cursor == history.results.last?.id && visible,
                  "Keep the last selected \(layout.rawValue) item fully visible after resize")
        }
        app.dismiss()
        app.showPanel()
        check(panel.frame.height == height, "Remember the resized \(layout.rawValue) height")
        await settle()
        click(panel, at: NSPoint(x: panel.frame.width / 2, y: panel.frame.height - 7), times: 2)
        await settle()
        check(panel.frame == original && history.defaults.double(forKey: layout.heightKey) == 0,
              "Double-click the grip to restore the default \(layout.rawValue) height")
        if layout != .list {
            for _ in 0..<3 { key(panel, kVK_ANSI_Minus, text: "-", modifiers: .command) }
            await settle()
            check(panel.frame.height == (layout == .compact ? 194 : 264), "Keep \(layout.rawValue) usable at minimum height")
            snapshot(panel, "small-\(layout.rawValue.lowercased())")
            key(panel, kVK_ANSI_0, text: "0", modifiers: .command)
        }
    }

    func endOfResultsVisible(in view: NSView, layout: ShelfLayout) -> Bool {
        if let scroll = view as? NSScrollView, let window = scroll.window, let document = scroll.documentView {
            let frame = scroll.convert(scroll.bounds, to: nil)
            if frame.height > 100 && frame.midX <= window.frame.width / 2 {
                let area = scroll.documentVisibleRect
                return layout == .list ? area.maxY >= document.bounds.maxY - 1 : area.maxX >= document.bounds.maxX - 1
            }
        }
        return view.subviews.contains { endOfResultsVisible(in: $0, layout: layout) }
    }

    private func testNarrowShelf(_ app: AppController) async {
        let panel = app.panel
        let previous = panel.appearance
        defer { app.dismiss(); panel.appearance = previous }
        panel.appearance = NSAppearance(named: .aqua)
        history.layout = .list
        app.showPanel()
        await settle()
        let original = panel.frame
        panel.setFrame(NSRect(x: original.minX, y: original.minY, width: 850, height: 410), display: true)
        if let clip = history.results.first(where: { $0.kind == .link }) { history.select(clip.id) }
        await settle()
        snapshot(panel, "list-light")
        check(panel.contentView.flatMap(previewText) != nil, "A narrow list still shows the link preview")
        panel.setFrame(NSRect(x: original.minX, y: original.minY, width: 680, height: 380), display: true)
        await settle()
        snapshot(panel, "list-narrow")
        check(panel.contentView.flatMap(previewText) == nil, "Small windows make room for the results")
        history.move(-1, extend: true)
        key(panel, kVK_Return, text: "\r", modifiers: .option)
        history.draft?.join(with: .custom, custom: " • ")
        await settle()
        panel.setFrame(NSRect(x: original.minX, y: original.minY, width: 680, height: 380), display: true)
        await settle()
        snapshot(panel, "editor-narrow")
        check(panel.frame.width == 680 && panel.firstResponder is NSTextView, "Edit a combined draft in a narrow window")
    }
}
#endif

#if DEBUG
import AppKit
import Carbon

extension SmokeTest {
    func testCopyTiming(_ app: AppController) {
        board.clearContents()
        board.setString("Latest field", forType: .string)
        app.showPanel()
        key(app.panel, kVK_Return, text: "\r")
        check(!app.panel.isVisible && board.string(forType: .string) == "Latest field",
              "Immediate Return after a copy uses the latest item")
        board.clearContents()
        board.setString("Before starting", forType: .string)
        app.showStack()
        history.poll()
        app.toggleStackPause()
        board.clearContents()
        board.setString("Before resuming", forType: .string)
        app.toggleStackPause()
        history.poll()
        check(history.stack.entries.isEmpty && history.results.first?.text == "Before resuming",
              "Starting and resuming a stack keep earlier copies in History only")
        if let id = history.results.first?.id {
            history.stack.add([id])
            board.clearContents()
            board.setString("Before editing", forType: .string)
            app.editStack()
            check(history.draft?.text == "Before resuming\nBefore editing" && history.draft?.ids == history.stack.ids,
                  "The stack editor includes a copy that arrived before the timer fired")
            app.cancelDraft()
        }
        app.endStack()

        guard let id = history.add(.text("Chosen from the shelf")) else {
            check(false, "Prepare a stack selection")
            return
        }
        app.showPanel()
        board.clearContents()
        board.setString("Before adding from the shelf", forType: .string)
        app.enqueue([id])
        history.poll()
        check(!app.panel.isVisible && history.stack.ids == [id] &&
              history.results.first?.text == "Before adding from the shelf",
              "Starting a stack from the shelf keeps a pending copy in History only")
        app.showPanel()
        board.clearContents()
        board.setString("Between two additions", forType: .string)
        app.enqueue([id])
        history.poll()
        let queue = history.stack.ids.compactMap { history.library.clips[$0]?.text }
        check(queue == ["Chosen from the shelf", "Between two additions", "Chosen from the shelf"] &&
              board.string(forType: .string) == "Between two additions",
              "Adding to a running stack keeps the order of pending copies and selections")
        app.endStack()
    }

    func testCopyOnlyMode(_ app: AppController) async {
        guard let first = history.add(.text("Front desk")), let last = history.add(.text("Room 14")) else {
            check(false, "Prepare two items for Copy Only")
            return
        }
        let before = history.library
        history.copyOnlyMode = true
        defer { app.dismiss(); app.endStack(); history.copyOnlyMode = false }
        let reopened = try? History(store: history.store, board: board, defaults: history.defaults)
        check(reopened?.copyOnlyMode == true && reopened?.directPasteEnabled == false,
              "Copy Only stays active after reopening the library")
        app.showPanel()
        history.select(first)
        key(app.panel, kVK_Return, text: "\r")
        await settle()
        check(!app.panel.isVisible && board.string(forType: .string) == "Front desk" && history.library == before,
              "Return copies without promoting the item in Copy Only")
        app.showPanel()
        app.showPasteSpecial([first, last])
        key(app.panel, kVK_Return, text: "\r", modifiers: .command)
        await settle()
        check(board.string(forType: .string) == "Front desk\nRoom 14" && history.library == before,
              "Copy a combined draft without changing History")
        history.stack.add([first, last])
        let version = board.changeCount
        app.handleShortcut(.next)
        app.handleShortcut(.all)
        check(history.stack.ids == [first, last] && board.changeCount == version,
              "Late stack shortcuts keep the queue and clipboard in Copy Only")
        if let item = history.stack.entries.first { app.pasteStack(item.id) }
        check(history.stack.ids == [last] && board.string(forType: .string) == "Front desk" && history.library == before,
              "An explicit stack choice still copies and consumes one item")
        if let item = history.stack.entries.first { app.pasteStack(item.id) }
        check(history.stack.state == .closed && board.string(forType: .string) == "Room 14" && history.library == before,
              "Accept the next Copy Only choice as soon as the first write finishes")
    }

    func testStack(_ app: AppController) async {
        let panel = app.panel
        let queue = history.results.prefix(3).map(\.id)
        history.stack.add(queue)
        app.showStackPanel()
        await settle()
        check(app.stackPanel?.isVisible == true, "Stack floats above the destination")
        if let stack = app.stackPanel { snapshot(stack, "stack") }
        let dragTypes = app.stackPanel?.contentView?.registeredDraggedTypes ?? []
        check(dragTypes.contains(.fileURL) && dragTypes.contains(.string) && dragTypes.contains(.tabularText),
              "Stack accepts files, text and spreadsheet rows")
        let workspace = NotificationCenter()
        app.observeActivity(in: workspace)
        workspace.post(name: NSWorkspace.screensDidSleepNotification, object: nil)
        workspace.post(name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
        workspace.post(name: NSWorkspace.screensDidWakeNotification, object: nil)
        let library = history.library
        board.clearContents()
        board.setString("Before switching back", forType: .string)
        history.poll()
        app.showPanel()
        check(!panel.isVisible && app.stackPanel?.isVisible == false && history.library == library,
              "A display wake alone does not reopen an inactive session")
        board.clearContents()
        board.setString("Before resuming", forType: .string)
        workspace.post(name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)
        history.poll()
        await settle()
        check(history.library == library && history.stack.ids == queue && history.stack.state == .paused &&
              app.stackPanel?.frame.height == 50, "Sleep hides the stack contents and preserves the queue")
        if let stack = app.stackPanel { snapshot(stack, "stack-paused") }
        app.toggleStackPause()
        await settle()
        check(history.stack.ids == queue && history.stack.state == .collecting &&
              app.stackPanel?.frame.height ?? 0 > 100, "Resume shows the same stack in order")
        app.editStack()
        await settle()
        check(history.draft?.ids == queue && app.stackPanel?.isVisible == false, "Edit the floating stack as a draft")
        key(panel, kVK_Escape)
        await settle()
        check(history.stack.ids == queue && !panel.isVisible && app.stackPanel?.isVisible == true,
              "Cancel keeps the stack and returns to the destination")
        app.editStack()
        history.draft?.join(with: .tab)
        let expected = queue.compactMap { history.library.clips[$0]?.text }.joined(separator: "\t")
        history.stack.add([queue[0]])
        app.submitDraft(copyOnly: true)
        check(board.string(forType: .string) == expected && history.stack.ids == [queue[0]] &&
              history.stack.state == .paused, "Copy a stack draft and keep later entries with normal ⌘V")
        app.endStack()
        check(app.stackPanel?.isVisible == false, "End Stack hides the queue")
    }

    func testSplitStack(_ app: AppController) async {
        guard #available(macOS 14.4, *) else { return }
        guard let id = history.add(.text("Sofie\tBerg\tLindenweg 2\r\n10115\tBerlin\tGermany")) else {
            check(false, "Prepare the address")
            return
        }
        defer { app.dismiss(); app.endStack() }
        history.change { $0.clips[id]?.title = "Home address" }
        let library = history.library
        let version = board.changeCount
        app.showPanel()
        history.reveal(id, in: nil)
        await settle()
        guard let menu = app.itemActionsMenu()?.item(withTitle: "Split into Stack")?.submenu,
              let index = menu.items.firstIndex(where: { $0.title == "By Tab and Line" }) else {
            check(false, "Offer to split a spreadsheet row")
            return
        }
        check(menu.item(withTitle: "By Line") != nil, "Offer whole lines as well as cells")
        menu.performActionForItem(at: index)
        await settle()
        let fields = ["Sofie", "Berg", "Lindenweg 2", "10115", "Berlin", "Germany"]
        check(app.stackPanel?.isVisible == true && history.stack.entries.compactMap(\.fragment) == fields,
              "Show all six fields in reading order")
        if let stack = app.stackPanel { snapshot(stack, "stack-split") }
        check(board.changeCount == version && history.library == library, "Split without changing the clipboard or original")
        app.editStack()
        await settle()
        check(history.draft?.text == fields.joined(separator: "\n"), "Edit split fields together")
        history.draft?.join(with: .comma)
        app.submitDraft(copyOnly: true)
        check(board.string(forType: .string) == fields.joined(separator: ", ") && history.stack.state == .closed,
              "Copy the joined fields and finish the stack")

        for (text, title, expected) in [
            ("\"Berg, Sofie\", London, \"A\"\"B\"", "By Comma (CSV)", ["Berg, Sofie", "London", "A\"B"]),
            ("Kaffee; 4,25; \"Brot; groß\"", "By Semicolon", ["Kaffee", "4,25", "Brot; groß"])
        ] {
            guard let item = history.add(.text(text)) else { check(false, "Prepare a list"); return }
            let previous = board.changeCount
            app.showPanel()
            history.reveal(item, in: nil)
            await settle()
            guard let choices = app.itemActionsMenu()?.item(withTitle: "Split into Stack")?.submenu,
                  let action = choices.items.firstIndex(where: { $0.title == title }) else {
                check(false, "Offer \(title) for a single row")
                return
            }
            choices.performActionForItem(at: action)
            await settle()
            check(history.stack.entries.compactMap(\.fragment) == expected && board.changeCount == previous,
                  "\(title) keeps quoted separators and the original clipboard")
            app.endStack()
        }
    }

    enum PasteMode { case single, special, stack }

    func testReceiver(_ app: AppController, mode: PasteMode) async {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: ".build/Receiver")
        let suffix = " opens at 18:00"
        let expected = mode == .stack ? ["Summer exhibition", "Meet at 9:30 by the station", "Summer exhibition"] :
            ["Summer exhibition" + (mode == .special ? suffix : "")]
        process.arguments = [board.name.rawValue] + expected
        do { try process.run() }
        catch { check(false, "Start receiver"); return }
        receiverPID = process.processIdentifier
        defer {
            if process.isRunning { process.terminate() }
            receiverPID = nil
        }
        for _ in 0..<10 {
            await settle()
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == receiverPID { break }
        }
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == receiverPID else {
            check(false, "Activate test receiver")
            return
        }
        app.showPanel()
        await settle()
        check(NSWorkspace.shared.frontmostApplication?.processIdentifier == receiverPID, "Preserve destination focus")
        if mode == .single, let other = history.results.first(where: { $0.text != "Summer exhibition" }) {
            app.paste([other.id])
            app.activityChanged(.init(name: NSWorkspace.screensDidSleepNotification))
            app.activityChanged(.init(name: NSWorkspace.screensDidWakeNotification))
            await settle()
            check(process.isRunning, "Screen sleep cancels a pending paste before it reaches the destination")
            app.showPanel()
            await settle()
        }
        if let sample = history.results.first(where: { $0.text == "Summer exhibition" }) { history.select(sample.id) }
        if mode == .stack {
            let ids = expected.compactMap { text in history.results.first { $0.text == text }?.id }
            app.enqueue(ids)
            await settle()
            check(history.stack.ids == ids && ids.count == 3, "Queue repeated values for the test receiver")
            for entry in history.stack.entries {
                app.pasteStack(entry.id)
                await settle()
            }
            check(history.stack.state == .closed, "The last paste closes the stack")
            app.endStack()
        } else if mode == .special {
            key(app.panel, kVK_Return, text: "\r", modifiers: .option)
            await settle()
            guard let editor = app.panel.firstResponder as? NSTextView, history.draft != nil else {
                check(false, "Activate Paste Special with a destination")
                app.dismiss()
                return
            }
            editor.insertText(suffix, replacementRange: NSRange(location: editor.string.utf16.count, length: 0))
            key(app.panel, kVK_Return, text: "\r", modifiers: .command)
        } else {
            key(app.panel, kVK_Return, text: "\r")
        }
        for _ in 0..<5 {
            await settle()
            if !process.isRunning { break }
        }
        let label = switch mode {
        case .single: "Other app receives Command-V and inserts the expected text"
        case .special: "Other app inserts the edited draft"
        case .stack: "Other app inserts three stack entries in order, including a repeat"
        }
        check(!process.isRunning && process.terminationStatus == 0, label)
    }
}
#endif

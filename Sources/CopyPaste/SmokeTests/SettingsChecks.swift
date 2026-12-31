#if DEBUG
import AppKit
import Carbon

extension SmokeTest {
    func testFirstCopy(_ app: AppController) async {
        history.unavailableShortcuts = [.panel, .stack]
        app.showPanel()
        await settle()
        snapshot(app.panel, "first-copy")
        key(app.panel, kVK_Escape)
        check(!app.panel.isVisible && history.results.isEmpty, "Escape closes a new shelf with no clips")

        board.clearContents()
        board.setString("Earlier line", forType: .string)
        history.poll()
        board.clearContents()
        board.setString("Latest line", forType: .string)
        app.toggle()
        await settle()
        check(history.results.map(\.text) == ["Latest line", "Earlier line"],
              "Use the menu bar to find both copies before the next timer tick")
        key(app.panel, kVK_RightArrow)
        key(app.panel, kVK_Return, text: "\r")
        check(!app.panel.isVisible && board.string(forType: .string) == "Earlier line",
              "Choose the earlier clip without a global shortcut")
        history.unavailableShortcuts = []
        history.prune(clear: true)
        history.notice = nil
    }

    func testPrivacy(_ app: AppController) async {
        guard let choices = app.statusMenu().item(withTitle: "Pause For")?.submenu,
              let item = choices.item(withTag: PauseDuration.fifteenMinutes.rawValue) else {
            check(false, "Menu bar offers pause durations")
            return
        }
        choices.performActionForItem(at: choices.index(of: item))
        check(history.paused && history.resumeAt != nil && app.statusMenu().item(withTitle: "Resume History") != nil,
              "Timed pause from the menu bar")
        app.showPanel()
        await settle()
        snapshot(app.panel, "paused")
        let frame = app.panel.frame
        app.panel.setContentSize(NSSize(width: 610, height: frame.height))
        await settle()
        snapshot(app.panel, "paused-narrow")
        app.panel.setFrame(frame, display: true)
        let count = history.library.clips.count
        let timer = inDialog {
            NSApp.stopModal(withCode: .alertFirstButtonReturn)
        }
        app.ignoreSource(Source(name: "Notes", bundleID: "com.apple.Notes"))
        timer.invalidate()
        check(history.excluded == ["com.apple.Notes"] && history.library.clips.count == count,
              "Ignoring an app keeps its existing clips")
        app.showSettings(.privacy)
        await settle()
        if let window = app.preferences { snapshot(window, "privacy"); window.close() }
        history.paused = false
        testInterruptedPrompts(app)
    }

    private func testInterruptedPrompts(_ app: AppController) {
        guard let project = history.library.projects.first else { check(false, "Find a test project"); return }
        let before = history.library
        let version = board.changeCount

        func interrupt(_ action: () -> Void) {
            app.showPanel()
            let sleep = inDialog {
                if let field = NSApp.modalWindow?.firstResponder as? NSTextView, field.delegate is NSSecureTextField {
                    field.insertText(UUID().uuidString, replacementRange: field.selectedRange())
                }
                app.activityChanged(.init(name: NSWorkspace.screensDidSleepNotification))
                app.activityChanged(.init(name: NSWorkspace.screensDidWakeNotification))
            }
            // A late click must not be accepted, even after an immediate wake.
            let lateClick = Timer(timeInterval: 0.8, repeats: false) { _ in
                MainActor.assumeIsolated {
                    if let editor = NSApp.modalWindow?.firstResponder as? NSTextView, editor.string.isEmpty {
                        NSApp.abortModal()
                    } else { NSApp.stopModal(withCode: .alertFirstButtonReturn) }
                }
            }
            RunLoop.main.add(lateClick, forMode: .modalPanel)
            action()
            check(!sleep.isValid && lateClick.isValid && !app.dialogOpen && !app.panel.isVisible,
                  "Sleep closes the pending decision before a late click")
            sleep.invalidate()
            lateClick.invalidate()
        }

        interrupt { app.deleteProject(project) }
        check(history.library == before && (try? history.store.load()) == before,
              "An interrupted confirmation keeps the project")
        interrupt {
            let password = app.projectPassword(confirm: false)
            check(password == nil, "An interrupted password prompt cancels the transfer")
        }
        check(board.changeCount == version, "Interrupting a dialog keeps the clipboard")
    }

    func testCleanup(_ app: AppController) async {
        app.showSettings(.general)
        await settle()
        if let window = app.preferences { snapshot(window, "general") }
        app.showSettings(.history)
        await settle()
        guard let window = app.preferences else { check(false, "Open history settings"); return }
        defer { window.close() }
        snapshot(window, "history-settings")
        let project = Project(name: "Saved for later", color: 2)
        history.change { $0.projects.append(project) }
        guard let kept = history.add(.text("Keep this note"), to: project.id),
              let deleted = history.add(.text(String(repeating: "Temporary note\n", count: 8_000))) else {
            check(false, "Prepare saved and temporary notes")
            return
        }
        let before = history.library
        let version = board.changeCount
        func review(_ request: HistoryCleanup, _ answer: NSApplication.ModalResponse, snapshot name: String) -> Bool {
            history.clean(request) { review in
                let timer = inDialog {
                    if let dialog = NSApp.modalWindow { self.snapshot(dialog, name) }
                    NSApp.stopModal(withCode: answer)
                }
                defer { timer.invalidate() }
                return app.confirmCleanup(request, review: review)
            }
        }
        let limits = history.limits
        let target = HistoryCleanup.limits(HistoryLimits(days: 0, unpinnedBytes: 1))
        check(!review(target, .alertSecondButtonReturn, snapshot: "history-target-review") &&
              history.limits == limits && history.library == before && board.changeCount == version,
              "Cancel the storage target without changing the library or clipboard")
        let request = HistoryCleanup.clear(CleanupFilter(source: .local, kind: .text))
        check(!review(request, .alertSecondButtonReturn, snapshot: "history-review") && history.library == before && window.isVisible,
              "Cancel history cleanup without losing any saved items")
        check(review(request, .alertFirstButtonReturn, snapshot: "history-review") && history.library.clips[kept]?.inHistory == false &&
              history.library.clips[deleted] == nil && history.library.projects == before.projects,
              "Confirmed app and type cleanup preserves project items")
        check(!history.canUndo && !history.canRedo && board.changeCount == version &&
              (try? history.store.load()) == history.library, "Clear persists without changing the clipboard")
        await settle()
        snapshot(window, "history-cleaned")
        history.change { $0.clips[kept]?.title = "Keep this label" }
        let saved = history.library
        guard let usage = try? history.store.usage(), usage.reusableBytes > 0 else {
            check(false, "Deletion leaves reusable storage")
            return
        }
        for answer in [NSApplication.ModalResponse.alertSecondButtonReturn, .alertFirstButtonReturn] {
            Task {
                await settle()
                if let sheet = window.attachedSheet { window.endSheet(sheet, returnCode: answer) }
                else { check(false, "Confirm space reclamation in Settings") }
            }
            do {
                let result = try await app.reclaimSpace(usage)
                if answer == .alertSecondButtonReturn {
                    check(result == nil && (try? history.store.usage().fileBytes) == usage.fileBytes,
                          "Cancel space reclamation before it changes the library")
                } else {
                    check((result?.returned ?? 0) > 0 && result?.usage.reusableBytes == 0,
                          "Return unused space to macOS")
                }
            } catch { check(false, "Reclaim storage after cleanup") }
        }
        check(history.library == saved && (try? history.store.load()) == saved && history.canUndo &&
              board.changeCount == version && !app.dialogOpen, "Keep saved items, Undo and the clipboard after reclaiming space")
    }

    func testShortcuts(_ app: AppController) async {
        let before = history.bindings
        let otherApp = Shortcuts()
        let taken = KeyChord(key: kVK_ANSI_J, modifiers: cmdKey | shiftKey | controlKey | optionKey, character: "J")
        _ = otherApp.register(.stack, taken)
        history.bindings.panel = taken
        app.checkShortcuts()
        check(history.shelfShortcut == nil && history.suggestedShelfShortcut == .alternate,
              "Only offer a replacement for the unavailable shortcut")
        let menu = app.statusMenu()
        if let item = menu.item(withTitle: "Change Unavailable Shortcuts…") {
            menu.performActionForItem(at: menu.index(of: item))
        }
        check(app.preferences?.isVisible == true && history.shortcutWarning?.contains(taken.label) == true,
              "Reach shortcut settings from the menu bar when the shelf shortcut is unavailable")
        if app.preferences?.isVisible != true { app.showSettings(.shortcuts) }
        await settle()
        guard let window = app.preferences else { check(false, "Open shortcut settings"); return }
        defer { window.close() }
        snapshot(window, "shortcut-conflict")
        history.bindings = before
        app.checkShortcuts()
        await settle()
        snapshot(window, "shortcuts")
        history.recordingShortcut = .panel
        key(window, kVK_ANSI_C, text: "c", modifiers: [.command, .shift])
        check(history.shortcutError != nil && history.bindings == before, "Reject a duplicate global shortcut")
        key(window, kVK_Escape)
        check(history.recordingShortcut == nil && history.bindings == before, "Cancel recording with Escape")
        history.recordingShortcut = .panel
        let modifiers: NSEvent.ModifierFlags = [.control, .option, .shift, .command]
        key(window, kVK_ANSI_K, text: "k", modifiers: modifiers)
        let saved = KeyBindings.load(from: history.defaults)
        check(saved.panel.key == kVK_ANSI_K && history.recordingShortcut == nil, "Record and persist a new global shortcut")
        check(history.shelfShortcut == saved.panel && history.suggestedShelfShortcut == nil,
              "Drop the shortcut warning immediately after a successful change")
        app.setShortcut(.panel, to: taken)
        check(history.shortcutError != nil && history.bindings == saved && !otherApp.register(.panel, saved.panel),
              "An unavailable replacement keeps the old registration and preference")
        history.recordingShortcut = .panel
        key(window, kVK_ANSI_K, text: "k", modifiers: [.control, .shift, .command])
        check(history.bindings.panel.modifiers == cmdKey | shiftKey | controlKey && otherApp.register(.panel, saved.panel),
              "A valid replacement releases the previous chord")
        app.setShortcut(.all, to: taken)
        check(history.shortcutError != nil && history.bindings.active(.all) == .pasteAll,
              "Reject unavailable stack shortcuts before starting a stack")
        history.recordingShortcut = .next
        key(window, kVK_ANSI_U, text: "u", modifiers: modifiers)
        let next = history.bindings.next
        check(next.key == kVK_ANSI_U && otherApp.register(.next, next),
              "A custom Paste Next stays available to other apps while in Settings")
        app.setShortcut(.next, to: nil)
        check(KeyBindings.load(from: history.defaults).active(.next) == nil, "Turn off Paste Next and keep its last shortcut")
        history.recordingShortcut = .pause
        key(window, kVK_ANSI_V, text: "v", modifiers: .command)
        check(history.shortcutError != nil && history.bindings.active(.pause) == nil, "Keep ordinary paste out of global shortcuts")
        history.recordingShortcut = .next
        key(window, kVK_ANSI_V, text: "v", modifiers: .command)
        check(history.bindings.active(.next) == .pasteNext && history.recordingShortcut == nil, "Restore ⌘V only for Paste Next")
        app.setShortcut(.panel, to: nil)
        check(otherApp.register(.pause, history.bindings.panel), "Turning off a global shortcut releases it immediately")

        history.recordingShortcut = .pin
        app.showPanel()
        await settle()
        check(history.recordingShortcut == nil && window.contentView == nil && !window.isVisible,
              "Opening the shelf stops shortcut recording and releases Settings")
        app.dismiss()
        app.showSettings(.history)
        await settle()
        check(window.isVisible && window.contentView != nil, "Reopen Settings after using the shelf")
        window.close()
        await settle()
        check(window.contentView == nil, "Closed Settings stop following library changes")
    }
}
#endif

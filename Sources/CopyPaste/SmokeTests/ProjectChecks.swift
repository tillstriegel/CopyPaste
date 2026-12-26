#if DEBUG
import AppKit
import Carbon
import SQLite3
import SwiftUI

extension SmokeTest {
    func testProjectTransfer(_ app: AppController) async {
        app.showPanel()
        defer { app.dismiss() }
        testProjectPassword(app)
        let project = Project(name: "Print orders", color: 2)
        history.change { $0.projects.append(project) }
        history.add(.text("Two prints, A3"), to: project.id)
        history.add(.text("Use matte paper"), to: project.id)
        let url = folder.appendingPathComponent("Sample").appendingPathExtension(ProjectFile.fileExtension)
        let before = history.library
        let version = board.changeCount
        do {
            try await ProjectFile.export(project.id, in: before, store: history.store, to: url)
        } catch { check(false, "Export a generated project"); return }
        history.filter.query = "matte"
        await settle()
        for confirm in [false, true] {
            let timer = inDialog {
                if let window = NSApp.modalWindow {
                    self.check(app.dialogOpen && window.defaultButtonCell?.title == "Import 2 Items",
                               "Ask before adding any items from a project file")
                    self.snapshot(window, "import-project")
                } else { self.check(false, "Show the import dialog") }
                if confirm {
                    self.history.add(.text("Copied during import"))
                    self.holdLibraryUntilRetry()
                }
                NSApp.stopModal(withCode: confirm ? .alertFirstButtonReturn : .alertSecondButtonReturn)
            }
            await app.importProject(from: url)
            timer.invalidate()
            check(!app.dialogOpen && !history.transferringProject, "Restore shelf controls after the import dialog")
            if !confirm {
                check(history.library == before && history.filter.query == "matte",
                      "Cancel leaves the library and search unchanged")
            }
        }
        check(history.library.projects.last?.name == "Print orders (2)" &&
              history.results.map(\.text) == ["Two prints, A3", "Use matte paper"],
              "Show the new project with the original item order")
        history.undo()
        check(history.library.projects == before.projects && history.library.clips.count == before.clips.count + 1 &&
              history.results.contains { $0.text == "Copied during import" } && board.changeCount == version,
              "Undo the import without losing another copy or replacing the clipboard")

        app.dismiss()
        let current = history.library
        let review = inDialog {
            self.check(NSApp.modalWindow?.defaultButtonCell?.title == "Review" && !app.panel.isVisible,
                       "Ask before reading a project opened from Finder")
            NSApp.stopModal(withCode: .alertFirstButtonReturn)
            self.inDialog {
                self.check(NSApp.modalWindow?.defaultButtonCell?.title == "Import 2 Items" && !app.panel.isVisible,
                           "Keep the shelf hidden until the import is confirmed")
                NSApp.stopModal(withCode: .alertFirstButtonReturn)
            }
        }
        await app.openProjectFiles([url])
        review.invalidate()
        check(app.panel.isVisible && history.project == history.library.projects.last?.id &&
              history.results.map(\.text) == ["Two prints, A3", "Use matte paper"],
              "Show only the imported project after approval")
        history.undo()
        check(history.library == current && board.changeCount == version, "Undo the Finder import as a single edit")
        await testProjectReview(app, url: url)
    }

    private func testProjectReview(_ app: AppController, url: URL) async {
        @MainActor func table(in view: NSView) -> NSTableView? {
            if let table = view as? NSTableView { return table }
            for child in view.subviews {
                if let result = table(in: child) { return result }
            }
            return nil
        }

        let before = history.library
        let version = board.changeCount
        let importOne = inDialog {
            guard let window = NSApp.modalWindow, let view = window.contentView, let list = table(in: view) else {
                self.check(false, "Review the contents of the project before import")
                NSApp.abortModal()
                return
            }
            self.check(list.numberOfRows == 2 && list.numberOfSelectedRows == 2, "Start with the full project selected")
            list.selectRowIndexes([1], byExtendingSelection: false)
            self.check(window.defaultButtonCell?.title == "Import 1 Item", "Show the exact import count before saving")
            self.holdLibraryUntilRetry()
            NSApp.stopModal(withCode: .alertFirstButtonReturn)
        }
        await app.importProject(from: url)
        importOne.invalidate()
        let imported = history.library.projects.count > before.projects.count
        check(imported && history.results.map(\.text) == ["Use matte paper"] && board.changeCount == version,
              "Retry imports only the selected row")
        if imported { history.undo() }
        check(history.library == before, "Undo a partial import as one change")

        var fallback: Timer?
        let copy = inDialog {
            guard let window = NSApp.modalWindow, let view = window.contentView, let list = table(in: view),
                  let editor = window.firstResponder as? NSTextView, editor.delegate is NSSearchField else {
                self.check(false, "Search the project without changing the shelf search")
                NSApp.abortModal()
                return
            }
            editor.insertText("prints", replacementRange: editor.selectedRange())
            self.check(window.defaultButtonCell?.isEnabled == false, "Disable import until the new selection is ready")
            self.inDialog {
                self.check(list.numberOfRows == 1 && list.numberOfSelectedRows == 1, "Limit the selection to matches")
                self.key(window, kVK_DownArrow, text: "\u{f701}")
                guard window.firstResponder === list else {
                    self.check(false, "Move from project search to the matches")
                    NSApp.abortModal()
                    return
                }
                let privateCopy = NSPasteboardItem()
                privateCopy.setString("Before Copy Only", forType: .string)
                privateCopy.setData(Data(), forType: .init("org.nspasteboard.ConcealedType"))
                self.board.clearContents()
                self.board.writeObjects([privateCopy])
                let revision = self.board.changeCount
                fallback = self.inDialog {
                    self.history.poll(source: .local)
                    guard NSApp.modalWindow === window, window.defaultButtonCell?.title == "Copy Only" else {
                        self.check(false, "Retry Copy Only without switching to import")
                        NSApp.abortModal()
                        return
                    }
                    self.check(self.board.changeCount == revision && list.numberOfRows == 1 && list.numberOfSelectedRows == 1,
                               "Keep the new clipboard and selected search result until retry")
                    fallback = self.inDialog { NSApp.abortModal() }
                    self.key(window, kVK_Return, text: "\r")
                }
                self.key(window, kVK_ANSI_C, text: "c", modifiers: .command)
            }
        }
        await app.importProject(from: url)
        copy.invalidate()
        fallback?.invalidate()
        history.poll(source: .local)
        check(board.string(forType: .string) == "Two prints, A3" &&
              board.types?.contains(.init("org.nspasteboard.TransientType")) == true,
              "Copy only the match to the local clipboard")
        check(history.library == before && (try? history.store.load()) == before,
              "Copy from the project file without saving it to the library")
    }

    private func testProjectPassword(_ app: AppController) {
        let value = UUID().uuidString
        let before = history.library
        let timer = inDialog {
            guard let window = NSApp.modalWindow, let first = window.firstResponder as? NSTextView,
                  let password = first.delegate as? NSSecureTextField else {
                self.check(false, "Start in the secure password field")
                NSApp.abortModal()
                return
            }
            first.insertText(value, replacementRange: first.selectedRange())
            self.key(window, kVK_Tab, text: "\t")
            guard let second = window.firstResponder as? NSTextView,
                  let confirmation = second.delegate as? NSSecureTextField, password !== confirmation else {
                self.check(false, "Tab leads to a second secure field")
                NSApp.abortModal()
                return
            }
            second.insertText(value, replacementRange: second.selectedRange())
            self.board.clearContents()
            self.board.setString("During password entry", forType: .string)
            self.history.poll(source: .local)
            self.board.clearContents()
            self.board.setString("Before closing", forType: .string)
            NSApp.stopModal(withCode: .alertFirstButtonReturn)
        }
        let accepted = app.projectPassword(confirm: true)
        timer.invalidate()
        history.poll(source: .local)
        check(accepted == value && !app.dialogOpen, "Enter and confirm a project password using Tab")
        check(history.library == before, "Skip copies during and at the end of secure entry")
    }

    private func holdLibraryUntilRetry() {
        var db: OpaquePointer?
        guard sqlite3_open(folder.appendingPathComponent("Library.sqlite").path, &db) == SQLITE_OK,
              sqlite3_exec(db, "BEGIN IMMEDIATE", nil, nil, nil) == SQLITE_OK, let connection = db else {
            sqlite3_close(db)
            check(false, "Hold the test library during import")
            return
        }
        let before = history.library
        inDialog {
            sqlite3_exec(connection, "ROLLBACK", nil, nil, nil)
            sqlite3_close(connection)
            self.check(NSApp.modalWindow?.defaultButtonCell?.title == "Retry" && self.history.library == before,
                       "A busy library offers Retry without a partial import")
            NSApp.stopModal(withCode: .alertFirstButtonReturn)
        }
    }

    func testProjectTabs(_ app: AppController) async {
        history.show(nil)
        guard let oldest = history.results.last?.id else { check(false, "Find an item for the project"); return }
        let project = Project(name: "Print and distribution schedule", color: 2, members: [oldest])
        let panel = app.panel
        let version = board.changeCount
        guard history.change({ $0.projects.append(project) }) else { check(false, "Add a project tab"); return }
        let layout = history.layout
        history.layout = .cards
        defer {
            app.dismiss()
            history.undo()
            history.layout = layout
        }
        app.presentShelf(in: project.id)
        await settle()
        panel.setContentSize(NSSize(width: 640, height: 340))
        await settle()
        func atEnd(_ view: NSView) -> Bool {
            if let scroll = view as? NSScrollView, scroll.frame.height < 50, let document = scroll.documentView,
               document.bounds.width > scroll.bounds.width {
                return scroll.documentVisibleRect.maxX >= document.bounds.maxX - 1
            }
            return view.subviews.contains(where: atEnd)
        }
        check(history.project == project.id && panel.contentView.map(atEnd) == true,
              "Keep the active project tab visible on a narrow shelf")
        key(panel, kVK_LeftArrow, modifiers: [.shift, .command])
        check(history.project == nil && history.cursor == history.results.first?.id && history.cursor != oldest,
              "Jump from a distant project to the newest item in History")
        history.show(project.id)
        await settle()
        history.reveal(oldest, in: nil)
        await settle()
        let visible = panel.contentView.map { endOfResultsVisible(in: $0, layout: .cards) } == true
        check(history.cursor == oldest && visible, "Show in History scrolls to the same item in its new position")
        if #available(macOS 14.4, *) {
            let mail = Source(name: "Mail", bundleID: "test.mail")
            let root = NSHostingMenu(rootView: OpeningProjectMenu(project: project, current: mail, history: history))
            guard let menu = root.item(withTitle: "Open First In")?.submenu,
                  let index = menu.items.firstIndex(where: { $0.title == mail.name }) else {
                check(false, "Offer to open this project in the current app")
                return
            }
            menu.performActionForItem(at: index)
            await settle()
            check(history.openingProject(for: mail) == project.id && history.project == nil && history.cursor == oldest,
                  "Choose the first project for Mail without moving the selection")
            history.undo()
            check(history.openingProject(for: mail) == nil, "Undo the choice of project for Mail")
        }
        check(board.changeCount == version, "Changing the project view keeps the clipboard")
    }

    func testProjectPicker(_ app: AppController) async {
        let panel = app.panel
        let projects = history.library.projects
        history.show(nil)
        history.filter.query = "s"
        history.move(1, extend: true)
        let selection = history.selected
        await settle()
        let shelfLabel = app.search?.cell?.accessibilityLabel()
        panel.makeFirstResponder(app.search)
        key(panel, kVK_ANSI_D, text: "d", modifiers: .command)
        await settle()
        check(history.projectPicker?.mode == .pin && app.search?.currentEditor() != nil && selection.count == 2,
              "Find a pin destination while searching the shelf")
        let pickerLabel = app.search?.cell?.accessibilityLabel()
        check(shelfLabel?.isEmpty == false && pickerLabel?.isEmpty == false && pickerLabel != shelfLabel,
              "Distinguish project search from clipboard search for assistive apps")
        key(panel, kVK_ANSI_S, text: "s")
        await settle()
        check(history.projectPicker?.matches(projects).map(\.name) == ["Studio", "Snippets"],
              "Match project names separately from clip text")
        snapshot(panel, "projects")
        key(panel, kVK_Escape)
        await settle()
        check(history.projectPicker == nil && history.filter.query == "s" && history.selected == selection,
              "Cancel keeps the clip search and selection")
        key(panel, kVK_ANSI_P, text: "p", modifiers: .command)
        await settle()
        key(panel, kVK_DownArrow)
        key(panel, kVK_ANSI_D, text: "d", modifiers: .command)
        trySaveWhileBusy(app, selection: selection, destination: projects[1].id)
        key(panel, kVK_Return, text: "\r")
        await settle()
        check(history.library.projects[1].members == selection && history.project == nil && history.selected == selection,
              "Pin multiple clips without changing projects")
        history.notice = nil
        key(panel, kVK_ANSI_P, text: "p", modifiers: .command)
        await settle()
        key(panel, kVK_ANSI_S, text: "s")
        key(panel, kVK_ANSI_N, text: "n")
        await settle()
        let frame = panel.frame
        panel.setFrame(NSRect(x: frame.minX, y: frame.minY, width: 680, height: 320), display: true)
        await settle()
        snapshot(panel, "projects-narrow")
        check(panel.frame.width == 680 && history.projectPicker?.destination(in: history.library.projects)?.id == projects[1].id,
              "Find and preview a saved project at narrow width")
        key(panel, kVK_Return, text: "\r")
        await settle()
        check(history.project == projects[1].id && history.results.map(\.id) == selection && panel.frame.height == 334,
              "Return opens the matching project in the original shelf layout")
        let beforeMove = history.library
        let version = board.changeCount
        history.selectAll()
        key(panel, kVK_ANSI_D, text: "D", modifiers: [.command, .shift])
        await settle()
        history.projectPicker?.query = "Travel"
        await settle()
        check(history.projectPicker?.mode == .move, "Shift Command D offers to move the selection")
        trySaveWhileBusy(app, selection: selection, destination: projects[2].id)
        check(history.library == beforeMove && history.projectPicker?.query == "Travel",
              "Failed move keeps the source, target and search intact")
        key(panel, kVK_Return, text: "\r")
        await settle()
        check(history.projectPicker == nil && history.library.projects[1].members.isEmpty &&
              history.library.projects[2].members == selection && board.changeCount == version,
              "Retry moves the entire selection without changing the clipboard")
        history.undo()
        check(history.library == beforeMove, "Undo the move as one change")
        history.undo()
        check(history.library.projects == projects, "Undo the project pin as one change")
        history.show(nil)
        await settle()
    }

    private func trySaveWhileBusy(_ app: AppController, selection: [UUID], destination: UUID) {
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open(folder.appendingPathComponent("Library.sqlite").path, &db) == SQLITE_OK,
              sqlite3_exec(db, "BEGIN IMMEDIATE", nil, nil, nil) == SQLITE_OK else {
            check(false, "Hold the test library open during a project save")
            return
        }
        defer { sqlite3_exec(db, "ROLLBACK", nil, nil, nil) }
        key(app.panel, kVK_Return, text: "\r")
        let picker = history.projectPicker
        check(picker?.error != nil && picker?.selection == selection &&
              picker?.destination(in: history.library.projects)?.id == destination,
              "Keep the project and selection ready to retry after a failed save")
    }

    func createProject(_ app: AppController) {
        let timer = Timer(timeInterval: 0.45, repeats: false) { _ in
            MainActor.assumeIsolated {
                guard let window = NSApp.modalWindow, let editor = window.firstResponder as? NSTextView else {
                    self.check(false, "Project name field takes focus")
                    NSApp.abortModal()
                    return
                }
                editor.insertText("Design", replacementRange: editor.selectedRange())
                self.snapshot(window, "project")
                window.defaultButtonCell?.performClick(nil)
                if NSApp.modalWindow === window { NSApp.stopModal(withCode: .alertFirstButtonReturn) }
            }
        }
        RunLoop.main.add(timer, forMode: .modalPanel)
        app.editProject(pin: history.selected)
        check(history.library.projects.last?.name == "Design" && history.results.count == 1, "New project includes the selected item")
    }
}
#endif

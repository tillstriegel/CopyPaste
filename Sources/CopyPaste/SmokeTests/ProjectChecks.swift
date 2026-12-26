#if DEBUG
import AppKit
import Carbon
import SQLite3

extension SmokeTest {
    func testProjectPicker(_ app: AppController) async {
        let panel = app.panel
        let projects = history.library.projects
        history.show(nil)
        history.filter.query = "s"
        history.move(1, extend: true)
        let selection = history.selected
        await settle()
        panel.makeFirstResponder(app.search)
        key(panel, kVK_ANSI_D, text: "d", modifiers: .command)
        await settle()
        check(history.projectPicker?.mode == .pin && app.search?.currentEditor() != nil && selection.count == 2,
              "Find a pin destination while searching the shelf")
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
        tryPinWhileBusy(app, selection: selection, destination: projects[1].id)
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
        history.undo()
        check(history.library.projects == projects, "Undo the project pin as one change")
        history.show(nil)
        await settle()
    }

    private func tryPinWhileBusy(_ app: AppController, selection: [UUID], destination: UUID) {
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
              "Keep the project and selection ready to retry after a failed pin")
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

import AppKit

@MainActor
final class ProjectReview: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    let alert: NSAlert
    private let importButton: NSButton
    private let copyButton: NSButton?
    private let file: ProjectFile
    private let table = NSTableView()
    private let search = NSSearchField()
    private let count = NSTextField(labelWithString: "")
    private var visible: [Capture]
    private var searchTask: Task<Void, Never>?
    private var searchRevision = 0

    init(_ file: ProjectFile, name: String) {
        self.file = file
        visible = file.captures
        let alert = NSAlert()
        self.alert = alert
        alert.messageText = "Import “\(name)”?"
        importButton = alert.addButton(withTitle: "Import")
        alert.addButton(withTitle: "Cancel")
        copyButton = file.captures.isEmpty ? nil : alert.addButton(withTitle: "Copy Only")
        super.init()
        alert.window.level = .popUpMenu
        alert.window.sharingType = .none
        guard !visible.isEmpty else {
            alert.informativeText = "Create an empty project."
            return
        }
        alert.informativeText = "Import saves selected items in the unencrypted library. Copy Only puts them on the clipboard. File paths still point to the original locations."
        let width: CGFloat = 440
        let height = CGFloat(min(visible.count, 5)) * 44 + 12
        let group = NSView(frame: NSRect(x: 0, y: 0, width: width, height: height + 36))
        search.frame = NSRect(x: 0, y: height + 8, width: 250, height: 26)
        search.placeholderString = "Search project items"
        search.setAccessibilityLabel("Search project items")
        search.maximumRecents = 0
        search.delegate = self
        group.addSubview(search)
        count.frame = NSRect(x: 252, y: height + 12, width: width - 252, height: 18)
        count.font = .systemFont(ofSize: 12)
        count.textColor = .secondaryLabelColor
        count.alignment = .right
        group.addSubview(count)

        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        scroll.borderType = .bezelBorder
        scroll.hasVerticalScroller = true
        table.headerView = nil
        table.style = .inset
        table.rowHeight = 42
        table.allowsMultipleSelection = true
        table.setAccessibilityLabel("Project items")
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.addTableColumn(NSTableColumn(identifier: NSUserInterfaceItemIdentifier("item")))
        table.delegate = self
        table.dataSource = self
        scroll.documentView = table
        table.sizeLastColumnToFit()
        group.addSubview(scroll)
        alert.accessoryView = group
        alert.window.initialFirstResponder = search
        alert.window.makeFirstResponder(search)
        show(visible)
    }

    var selection: ProjectFile? {
        if file.captures.isEmpty { return file }
        guard searchTask == nil, table.numberOfSelectedRows > 0 else { return nil }
        let captures = table.selectedRowIndexes.map { visible[$0] }
        return ProjectFile(name: file.name, color: file.color, captures: captures)
    }

    func showFailure(_ message: String, copying: Bool) {
        alert.informativeText = message
        // After Copy Only fails, Return must never save items to the library.
        importButton.keyEquivalent = copying ? "" : "\r"
        copyButton?.keyEquivalent = copying ? "\r" : ""
        if copying { updateSelection() }
        else { importButton.title = "Retry" }
        // Return in the search field selects the first match instead.
        if !visible.isEmpty {
            alert.window.initialFirstResponder = table
            alert.window.makeFirstResponder(table)
        }
    }

    func cancelSearch() {
        searchRevision += 1
        searchTask?.cancel()
        searchTask = nil
    }

    func controlTextDidChange(_ notification: Notification) {
        cancelSearch()
        let query = search.stringValue
        guard !query.isEmpty else { show(file.captures); return }
        let captures = file.captures
        let revision = searchRevision
        searchTask = Task.detached(priority: .userInitiated) { [weak self] in
            var matcher = ClipMatcher(filter: Filter(query: query), now: Date())
            var matches: [Capture] = []
            for item in captures {
                guard !Task.isCancelled else { return }
                if matcher.matches(item.clip) { matches.append(item) }
            }
            // The modal event loop may not run tasks queued on the main actor.
            let result = matches
            RunLoop.main.perform(inModes: [.modalPanel, .default]) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.searchRevision == revision else { return }
                    self.searchTask = nil
                    self.show(result)
                }
            }
        }
        show([])
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        guard !textView.hasMarkedText() else { return false }
        let last = command == #selector(NSResponder.moveUp(_:))
        guard last || command == #selector(NSResponder.moveDown(_:)) ||
                command == #selector(NSResponder.insertNewline(_:)) else { return false }
        if !visible.isEmpty {
            let row = last ? visible.count - 1 : 0
            table.window?.makeFirstResponder(table)
            table.selectRowIndexes([row], byExtendingSelection: false)
            table.scrollRowToVisible(row)
        }
        return true
    }

    func handleCommand(_ key: String, repeating: Bool) -> Bool {
        switch key {
        case "a": table.selectAll(nil)
        case "f": search.selectText(nil)
        case "c": if !repeating { copyButton?.performClick(nil) }
        default: return false
        }
        return true
    }

    private func show(_ items: [Capture]) {
        visible = items
        table.reloadData()
        if !items.isEmpty {
            table.selectAll(nil)
            table.scrollRowToVisible(0)
        }
        updateSelection()
    }

    private func updateSelection() {
        let selected = table.numberOfSelectedRows
        importButton.isEnabled = selected > 0
        copyButton?.isEnabled = selected > 0
        if selected == 0 { importButton.title = "Import" }
        else { importButton.title = selected == 1 ? "Import 1 Item" : "Import \(selected.formatted()) Items" }
        if searchTask != nil { count.stringValue = "Searching…" }
        else if visible.isEmpty { count.stringValue = "No matches" }
        else { count.stringValue = "\(selected.formatted()) of \(file.captures.count.formatted()) selected" }
    }

    func tableViewSelectionDidChange(_ notification: Notification) { updateSelection() }
    func numberOfRows(in tableView: NSTableView) -> Int { visible.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let clip = visible[row].clip
        let cell = NSTableCellView(frame: NSRect(x: 0, y: 0, width: 400, height: 42))
        let icon = NSImageView(frame: NSRect(x: 3, y: 9, width: 24, height: 24))
        icon.image = NSImage(systemSymbolName: clip.kind.symbol, accessibilityDescription: nil)
        cell.addSubview(icon)
        func label(_ text: String, y: CGFloat, secondary: Bool = false) {
            let field = NSTextField(labelWithString: text)
            field.frame = NSRect(x: 34, y: y, width: 360, height: 17)
            field.autoresizingMask = .width
            field.lineBreakMode = .byTruncatingTail
            if secondary {
                field.font = .systemFont(ofSize: 11)
                field.textColor = .secondaryLabelColor
            }
            cell.addSubview(field)
        }
        let text = clip.text.prefix(160).split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        let showTextFirst = clip.title.isEmpty && !text.isEmpty
        let detail = showTextFirst || text.isEmpty ? clip.detail : text
        label(showTextFirst ? text : clip.label, y: 21)
        label(clip.kind.rawValue + " · " + detail, y: 2, secondary: true)
        return cell
    }
}

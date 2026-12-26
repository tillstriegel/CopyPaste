import AppKit

// Receive a real Command-V, but read only the isolated smoke-test pasteboard.
final class Receiver: NSObject, NSApplicationDelegate {
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 340, height: 90),
                          styleMask: [.titled], backing: .buffered, defer: false)
    let text = NSTextView()
    var pending = Array(CommandLine.arguments.dropFirst(2))
    var expected = ""
    func applicationDidFinishLaunching(_ notification: Notification) {
        let menu = NSMenu()
        let edit = NSMenu()
        let root = menu.addItem(withTitle: "Edit", action: nil, keyEquivalent: "")
        root.submenu = edit
        edit.addItem(withTitle: "Paste", action: #selector(pasteSample), keyEquivalent: "v").target = self
        NSApp.mainMenu = menu
        window.title = "CopyPaste • Test Receiver"
        window.contentView = text
        window.center()
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(text)
        NSApp.activate(ignoringOtherApps: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 12) { exit(1) }
    }

    @objc func pasteSample() {
        let board = NSPasteboard(name: .init(CommandLine.arguments[1]))
        guard board.name != NSPasteboard.general.name,
              !pending.isEmpty, let string = board.string(forType: .string) else { exit(2) }
        text.insertText(string, replacementRange: text.selectedRange())
        expected += pending.removeFirst()
        guard text.string == expected else { exit(3) }
        if pending.isEmpty { exit(0) }
    }
}

let application = NSApplication.shared
let receiver = Receiver()
application.delegate = receiver
application.setActivationPolicy(.regular)
application.run()

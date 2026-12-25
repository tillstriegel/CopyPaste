import AppKit
import SwiftUI

enum ShelfLayout: String, CaseIterable {
    case cards = "Cards", compact = "Compact", list = "List"

    var symbol: String {
        switch self {
        case .cards: return "rectangle.split.3x1"
        case .compact: return "rectangle.compress.vertical"
        case .list: return "list.bullet"
        }
    }
}

final class ShelfPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        level = .popUpMenu
        isFloatingPanel = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        animationBehavior = .none
        isRestorable = false
        sharingType = .none
        title = "CopyPaste"
    }

    static func display() -> NSScreen? {
        NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
    }

    static func placement(in frame: NSRect, layout: ShelfLayout, listHeight: CGFloat = 0) -> NSRect {
        let margin: CGFloat = 10
        let height: CGFloat
        switch layout {
        case .cards: height = 334
        case .compact: height = 224
        case .list:
            height = listHeight > 0 ? max(320, listHeight.rounded()) : min(480, (frame.height * 0.7).rounded())
        }
        return NSRect(x: frame.minX + margin, y: frame.minY + margin,
                      width: frame.width - 2 * margin, height: min(height, frame.height - 2 * margin))
    }

    func position(layout: ShelfLayout, listHeight: CGFloat) {
        guard let screen = screen ?? Self.display() else { return }
        let display = isVisible ? screen : Self.display() ?? screen
        setFrame(Self.placement(in: display.visibleFrame, layout: layout, listHeight: listHeight), display: true)
    }
}

struct ListResizeHandle: NSViewRepresentable {
    let defaults: UserDefaults

    func makeNSView(context: Context) -> Handle {
        let handle = Handle()
        handle.toolTip = "Drag to resize. Double-click to reset the height."
        handle.save = { [defaults] height in defaults.set(height, forKey: "listHeight") }
        return handle
    }

    func updateNSView(_ view: Handle, context: Context) {}

    final class Handle: NSView {
        var save: ((CGFloat) -> Void)?
        private var topOffset: CGFloat?

        override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeUpDown) }

        override func draw(_ dirtyRect: NSRect) {
            NSColor.tertiaryLabelColor.setFill()
            let rect = NSRect(x: bounds.midX - 24, y: bounds.midY - 2, width: 48, height: 4)
            NSBezierPath(roundedRect: rect, xRadius: 2, yRadius: 2).fill()
        }

        override func mouseDown(with event: NSEvent) {
            guard let panel = window as? ShelfPanel else { return }
            if event.clickCount == 2 {
                topOffset = nil
                save?(0)
                panel.position(layout: .list, listHeight: 0)
            } else {
                topOffset = panel.frame.height - event.locationInWindow.y
            }
        }

        override func mouseDragged(with event: NSEvent) {
            guard let panel = window as? ShelfPanel, let topOffset else { return }
            // The bottom edge stays fixed, so the pointer height is relative to the dock.
            panel.position(layout: .list, listHeight: max(1, event.locationInWindow.y + topOffset))
        }

        override func mouseUp(with event: NSEvent) {
            if topOffset != nil, let window { save?(window.frame.height) }
            topOffset = nil
        }
    }
}

struct Glass: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .hudWindow
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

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

    var heightKey: String {
        switch self {
        case .cards: return "cardsHeight"
        case .compact: return "compactHeight"
        case .list: return "listHeight"
        }
    }

    func cardSize(in area: CGSize) -> CGSize {
        // Leave space for the selection ring and shadow above and below each card.
        let height = max(1, area.height - 16)
        let width = self == .compact ? 203 + (height - 118) / 2 : 244 + (height - 228) / 2
        return CGSize(width: min(max(180, width.rounded()), max(1, area.width - 40)), height: height)
    }
}

final class ShelfPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    weak var textPreview: ClipTextView?
    weak var pdfPreview: ClipPDFView?
    var previewWindow: ShelfPanel?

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

    static func placement(in frame: NSRect, layout: ShelfLayout, preferredHeight: CGFloat = 0) -> NSRect {
        let margin: CGFloat = 10
        let requested = preferredHeight.isFinite && preferredHeight > 0 ? preferredHeight.rounded() : 0
        let height: CGFloat
        switch layout {
        case .cards: height = requested > 0 ? max(264, requested) : 334
        case .compact: height = requested > 0 ? max(194, requested) : 224
        case .list:
            height = requested > 0 ? max(320, requested) : min(480, (frame.height * 0.7).rounded())
        }
        return NSRect(x: frame.minX + margin, y: frame.minY + margin,
                      width: frame.width - 2 * margin, height: min(height, frame.height - 2 * margin))
    }

    static func placePreview(above shelf: NSRect, in display: NSRect) -> (shelf: NSRect, preview: NSRect) {
        let gap: CGFloat = 12
        let space = display.maxY - shelf.minY - 2 * gap
        // On short displays give the shelf at least 60% of the shared space
        // when it is tall enough to need it. Keep the saved height unchanged.
        let minimum = min(260, floor(space * 0.4))
        let height = min(490, max(minimum, space - shelf.height))
        let width = min(690, display.width - 40)
        let preview = NSRect(x: display.midX - width / 2, y: display.maxY - height - gap, width: width, height: height)
        var fitted = shelf
        fitted.size.height = min(shelf.height, space - height)
        return (fitted, preview)
    }

    func position(layout: ShelfLayout, preferredHeight: CGFloat) {
        guard let screen = screen ?? Self.display() else { return }
        let display = isVisible ? screen : Self.display() ?? screen
        var shelf = Self.placement(in: display.visibleFrame, layout: layout, preferredHeight: preferredHeight)
        if let previewWindow {
            let frames = Self.placePreview(above: shelf, in: display.visibleFrame)
            previewWindow.setFrame(frames.preview, display: true)
            shelf = frames.shelf
        }
        setFrame(shelf, display: true)
    }
}

struct ShelfResizeHandle: NSViewRepresentable {
    let defaults: UserDefaults
    let layout: ShelfLayout

    func makeNSView(context: Context) -> Handle {
        let handle = Handle()
        handle.toolTip = "Drag to resize. Double-click to reset the height."
        handle.save = { [defaults] layout, height in defaults.set(height, forKey: layout.heightKey) }
        return handle
    }

    func updateNSView(_ view: Handle, context: Context) { view.mode = layout }

    final class Handle: NSView {
        var save: ((ShelfLayout, CGFloat) -> Void)?
        var mode = ShelfLayout.list {
            didSet { if mode != oldValue { topOffset = nil } }
        }
        private var topOffset: CGFloat?
        private var resized = false

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeUpDown) }

        override func draw(_ dirtyRect: NSRect) {
            NSColor.tertiaryLabelColor.setFill()
            let rect = NSRect(x: bounds.midX - 24, y: bounds.midY - 2, width: 48, height: 4)
            NSBezierPath(roundedRect: rect, xRadius: 2, yRadius: 2).fill()
        }

        override func mouseDown(with event: NSEvent) {
            guard let panel = window as? ShelfPanel else { return }
            resized = false
            if event.clickCount == 2 {
                topOffset = nil
                save?(mode, 0)
                panel.position(layout: mode, preferredHeight: 0)
            } else {
                topOffset = panel.frame.height - event.locationInWindow.y
            }
        }

        override func mouseDragged(with event: NSEvent) {
            guard let panel = window as? ShelfPanel, let topOffset else { return }
            // The bottom edge stays fixed, so the pointer height is relative to the dock.
            let height = panel.frame.height
            panel.position(layout: mode, preferredHeight: max(1, event.locationInWindow.y + topOffset))
            if panel.frame.height != height { resized = true }
        }

        override func mouseUp(with event: NSEvent) {
            if resized, topOffset != nil, let window { save?(mode, window.frame.height) }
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

import AppKit
import SwiftUI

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

    static func placement(in frame: NSRect, compact: Bool) -> NSRect {
        let margin: CGFloat = 10
        return NSRect(x: frame.minX + margin, y: frame.minY + margin,
                      width: frame.width - 2 * margin, height: compact ? 224 : 334)
    }

    func position(compact: Bool) {
        guard let screen = screen ?? Self.display() else { return }
        let display = isVisible ? screen : Self.display() ?? screen
        setFrame(Self.placement(in: display.visibleFrame, compact: compact), display: true)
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

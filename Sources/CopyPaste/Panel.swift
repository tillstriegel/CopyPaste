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

    static func placement(in frame: NSRect, layout: ShelfLayout) -> NSRect {
        let margin: CGFloat = 10
        let height: CGFloat
        switch layout {
        case .cards: height = 334
        case .compact: height = 224
        case .list: height = min(480, (frame.height * 0.7).rounded())
        }
        return NSRect(x: frame.minX + margin, y: frame.minY + margin,
                      width: frame.width - 2 * margin, height: min(height, frame.height - 2 * margin))
    }

    func position(layout: ShelfLayout) {
        guard let screen = screen ?? Self.display() else { return }
        let display = isVisible ? screen : Self.display() ?? screen
        setFrame(Self.placement(in: display.visibleFrame, layout: layout), display: true)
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

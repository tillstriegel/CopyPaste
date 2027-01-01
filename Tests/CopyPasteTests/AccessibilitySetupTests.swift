import AppKit
import Testing
@testable import CopyPaste

@MainActor @Test func directPastePreviewAndRetryDoNotClaimAccess() {
    let setup = DirectPasteSetupState()
    setup.show(.example, trusted: false)
    setup.check(trusted: true)
    #expect(setup.step == .example)

    setup.show(.explanation, trusted: false)
    #expect(setup.step == .explanation)
    setup.show(.settings, trusted: false)
    setup.didOpenSettings(false)
    #expect(setup.step == .settings && setup.settingsOpenFailed)
    setup.check(trusted: false)
    #expect(setup.step == .settings)
    setup.didOpenSettings(true)
    #expect(!setup.settingsOpenFailed)
    setup.check(trusted: true)
    #expect(setup.step == .ready)
    setup.check(trusted: false)
    #expect(setup.step == .settings)
    setup.show(.settings, trusted: true) // macOS relaunched the app.
    #expect(setup.step == .ready)
}

@MainActor @Test func accessibilityGuideDistinguishesDropFromGrantAndRevocation() {
    let state = AccessibilityGuideState()
    state.dropped()
    state.didCheck(allowed: false)
    #expect(state.phase == .dropped)
    state.didCheck(allowed: true)
    #expect(state.phase == .ready)
    state.didCheck(allowed: false)
    #expect(state.phase == .drag)
}

@Test func accessibilityGuideFitsBesideSettingsOnEitherDisplay() throws {
    let display = CGRect(x: 0, y: 30, width: 1440, height: 860)
    let settings = CGRect(x: 360, y: 140, width: 720, height: 610)
    let right = try #require(AccessibilityGuidePlacement.beside(settings, in: display))
    #expect(right.frame.minX > settings.maxX && right.arrow == "arrow.left")
    let moved = settings.offsetBy(dx: 320, dy: 0)
    let left = try #require(AccessibilityGuidePlacement.beside(moved, in: display))
    #expect(left.frame.maxX < moved.minX && left.arrow == "arrow.right")

    let small = CGRect(x: -1024, y: 900, width: 1024, height: 690)
    let other = AccessibilityGuidePlacement.windowFrame(
        CGRect(x: -870, y: -640, width: 780, height: 610), primaryHeight: 900)
    #expect(other == CGRect(x: -870, y: 930, width: 780, height: 610))
    let edge = try #require(AccessibilityGuidePlacement.beside(other, in: small))
    #expect(small.contains(edge.frame) && edge.frame.maxX < other.midX)
    #expect(AccessibilityGuidePlacement.beside(other, in: display) == nil)
}

@MainActor @Test func accessibilityPanelUsesNativeAppFileURLDrag() throws {
    _ = NSApplication.shared
    let bundle = URL(fileURLWithPath: "/Applications/Synthetic CopyPaste.app", isDirectory: true)
    let panel = AccessibilityGuidePanel(application: bundle, onClose: {}, onBack: {})
    defer { panel.close() }
    #expect(panel.styleMask.contains(.nonactivatingPanel))
    #expect(panel.level == .floating && !panel.hidesOnDeactivate)

    func source(in view: NSView) -> AccessibilityAppDragView? {
        if let source = view as? AccessibilityAppDragView { return source }
        return view.subviews.lazy.compactMap { source(in: $0) }.first
    }

    let root = try #require(panel.contentView)
    root.layoutSubtreeIfNeeded()
    let drag = try #require(source(in: root))
    #expect(drag.acceptsFirstMouse(for: nil) && !drag.mouseDownCanMoveWindow)
    let point = CGPoint(x: drag.bounds.midX, y: drag.bounds.midY)
    #expect(root.hitTest(drag.convert(point, to: root.superview)) === drag)
    let writer = try #require(drag.dragItem(at: point).item as? NSURL)

    // Use a private test pasteboard to prove the data is a file URL, not
    // a promised file, text snippet or write to the user's clipboard.
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    #expect(board.writeObjects([writer]))
    let received = board.string(forType: .fileURL).flatMap { URL(string: $0) }
    #expect(received?.standardizedFileURL == bundle.standardizedFileURL)
}

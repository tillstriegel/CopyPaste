import SwiftUI

struct ImageCanvas: NSViewRepresentable {
    @ObservedObject var editor: ImageEditor
    let image: CGImage

    func makeNSView(context: Context) -> ImageCanvasView {
        ImageCanvasView(image: image, editor: editor)
    }

    func updateNSView(_ view: ImageCanvasView, context: Context) {
        view.needsDisplay = true
        view.setAccessibilityValue(editor.selectionDescription)
    }
}

final class ImageCanvasView: NSView {
    private let image: NSImage
    private let editor: ImageEditor
    private var start: CGPoint?
    private var geometry: ImageGeometry { ImageGeometry(pixels: editor.draft.size, display: bounds.size) }

    init(image: CGImage, editor: ImageEditor) {
        self.editor = editor
        self.image = NSImage(cgImage: image, size: editor.draft.size)
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("Image to edit")
        setAccessibilityHelp("Add a centered area, then use arrows to move it. Hold Shift to resize or Option for ten pixels.")
    }

    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }

    override func mouseDown(with event: NSEvent) {
        guard editor.ready else { return }
        window?.makeFirstResponder(self)
        start = convert(event.locationInWindow, from: nil)
        editor.drawing = editor.draft.edits
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start else { return }
        let end = convert(event.locationInWindow, from: nil)
        let draft = editor.draft
        let crop = draft.tool == .crop ? draft.edits.crop : nil
        if let rect = geometry.rectangle(from: start, to: end, crop: crop) {
            editor.drawing = draft.adding(rect)
        } else {
            editor.drawing = draft.edits
        }
    }

    override func mouseUp(with event: NSEvent) {
        guard let start else { return }
        if convert(event.locationInWindow, from: nil) != start {
            mouseDragged(with: event)
            if let edits = editor.drawing { editor.draft.apply(edits) }
        }
        self.start = nil
        editor.drawing = nil
    }

    override func draw(_ dirtyRect: NSRect) {
        image.draw(in: bounds, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        let edits = editor.drawing ?? editor.draft.edits
        NSColor.black.setFill()
        for rect in edits.covers { geometry.frame(for: rect).fill() }

        if let crop = edits.crop {
            let frame = geometry.frame(for: crop)
            let shade = NSBezierPath(rect: bounds)
            shade.appendRect(frame)
            shade.windingRule = .evenOdd
            NSColor.black.withAlphaComponent(0.58).setFill()
            shade.fill()
            outline(frame)
            if editor.draft.tool == .crop {
                for x in [frame.minX, frame.maxX] {
                    for y in [frame.minY, frame.maxY] {
                        let corner = NSBezierPath(ovalIn: NSRect(x: x - 4, y: y - 4, width: 8, height: 8))
                        NSColor.white.setFill()
                        corner.fill()
                        NSColor.black.setStroke()
                        corner.stroke()
                    }
                }
            }
        }
        if editor.draft.tool == .cover, let last = edits.covers.last {
            outline(geometry.frame(for: last).insetBy(dx: -1, dy: -1))
        }
    }

    private func outline(_ frame: NSRect) {
        let path = NSBezierPath(rect: frame)
        NSColor.black.setStroke()
        path.stroke()
        NSColor.white.setStroke()
        path.setLineDash([5, 3], count: 2, phase: 0)
        path.stroke()
    }
}

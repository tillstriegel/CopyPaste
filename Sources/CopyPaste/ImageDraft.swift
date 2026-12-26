import Foundation

enum ImageTool: String, CaseIterable {
    case crop = "Crop", cover = "Cover"
}

// The preview can have fewer pixels than the source. Store edits only in
// upright source pixels so resizing and zooming cannot change the result.
struct ImageGeometry {
    let pixels: CGSize
    let display: CGSize

    func frame(for rect: CGRect) -> CGRect {
        let x = display.width / pixels.width
        let y = display.height / pixels.height
        return CGRect(x: rect.minX * x, y: rect.minY * y, width: rect.width * x, height: rect.height * y)
    }

    private func point(_ location: CGPoint) -> CGPoint {
        CGPoint(x: min(pixels.width, max(0, location.x * pixels.width / display.width)),
                y: min(pixels.height, max(0, location.y * pixels.height / display.height)))
    }

    func rectangle(from start: CGPoint, to end: CGPoint, crop: CGRect?) -> CGRect? {
        guard display.width > 0, display.height > 0, start.x.isFinite, start.y.isFinite,
              end.x.isFinite, end.y.isFinite else { return nil }
        var a = point(start)
        let b = point(end)
        if let crop {
            let frame = frame(for: crop)
            let left = start.x < frame.midX
            let top = start.y < frame.midY
            let dx = abs(start.x - (left ? frame.minX : frame.maxX))
            let dy = abs(start.y - (top ? frame.minY : frame.maxY))
            if dx <= 9 && dy <= 9 {
                // Hold the opposite corner when resizing.
                a = CGPoint(x: left ? crop.maxX : crop.minX, y: top ? crop.maxY : crop.minY)
            } else if frame.contains(start) {
                let x = min(pixels.width - crop.width, max(0, crop.minX + (b.x - a.x).rounded()))
                let y = min(pixels.height - crop.height, max(0, crop.minY + (b.y - a.y).rounded()))
                return CGRect(origin: CGPoint(x: x, y: y), size: crop.size)
            }
        }
        guard a.x != b.x, a.y != b.y else { return nil }
        // Round outward to include every pixel touched by a cover.
        let x = floor(min(a.x, b.x))
        let y = floor(min(a.y, b.y))
        return CGRect(x: x, y: y, width: ceil(max(a.x, b.x)) - x, height: ceil(max(a.y, b.y)) - y)
    }
}

struct ImageDraft {
    let size: CGSize
    var tool = ImageTool.crop
    private(set) var edits = ImageEdits()
    private var past: [ImageEdits] = []
    private var future: [ImageEdits] = []

    init(size: CGSize) { self.size = size }

    var canUndo: Bool { !past.isEmpty }
    var canRedo: Bool { !future.isEmpty }
    var selection: CGRect? { tool == .crop ? edits.crop : edits.covers.last }

    func adding(_ rect: CGRect) -> ImageEdits {
        var next = edits
        if tool == .crop { next.crop = rect }
        else { next.covers.append(rect) }
        return next
    }

    mutating func addCenteredArea() {
        let bounds = CGRect(origin: .zero, size: size)
        let frame = tool == .cover ? edits.crop ?? bounds : bounds
        let width = max(1, floor(frame.width / 2))
        let height = max(1, floor(frame.height / 2))
        let x = floor(frame.midX - width / 2)
        let y = floor(frame.midY - height / 2)
        apply(adding(CGRect(x: x, y: y, width: width, height: height)))
    }

    mutating func adjust(dx: CGFloat, dy: CGFloat, resize: Bool) {
        guard var rect = selection else { return }
        if resize {
            rect.size.width = min(size.width - rect.minX, max(1, rect.width + dx))
            rect.size.height = min(size.height - rect.minY, max(1, rect.height + dy))
        } else {
            rect.origin.x = min(size.width - rect.width, max(0, rect.minX + dx))
            rect.origin.y = min(size.height - rect.height, max(0, rect.minY + dy))
        }
        var next = edits
        if tool == .crop { next.crop = rect }
        else { next.covers[next.covers.count - 1] = rect }
        apply(next)
    }

    mutating func apply(_ value: ImageEdits) {
        guard edits != value else { return }
        past.append(edits)
        if past.count > 20 { past.removeFirst() }
        edits = value
        future.removeAll()
    }

    mutating func undo() {
        guard let last = past.popLast() else { return }
        future.append(edits)
        edits = last
    }

    mutating func redo() {
        guard let last = future.popLast() else { return }
        past.append(edits)
        edits = last
    }
}

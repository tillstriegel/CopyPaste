import AppKit
import CoreImage
import ImageIO
import UniformTypeIdentifiers

enum ImageRotation {
    case left, right

    func apply(to payload: Payload) async throws -> Data {
        try EditableImage(payload).render(.rotate(self))
    }
}

// Rectangles use whole pixels from the top left of the upright image.
struct ImageEdits: Equatable {
    var crop: CGRect?
    var covers: [CGRect] = []
    var isEmpty: Bool { crop == nil && covers.isEmpty }
}

struct EditableImage {
    let size: CGSize
    private let data: Data
    private let bits: Int
    private let orientation: Int32
    private let originalSize: CGSize
    private var bitmap: CGImage?

    init(_ payload: Payload) throws {
        try Task.checkCancellation()
        guard payload.items.count == 1, let data = payload.imageData,
              let source = CGImageSourceCreateWithData(data as CFData, nil) else { throw AppError.damagedItem }
        let count = CGImageSourceGetCount(source)
        guard count > 0 else { throw AppError.damagedItem }
        guard count == 1 else {
            throw AppError("Choose a single, still image to edit.")
        }
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int, width > 0,
              let height = properties[kCGImagePropertyPixelHeight] as? Int, height > 0 else {
            throw AppError.damagedItem
        }
        // A highly compressed image can be much larger than the clipboard limit in memory.
        bits = (properties[kCGImagePropertyDepth] as? Int ?? 8) > 8 ? 16 : 8
        let bytesPerPixel = bits == 16 ? 8 : 4
        guard width <= 256 * 1024 * 1024 / bytesPerPixel / height else {
            throw AppError("This image is too large to edit at full resolution.")
        }
        self.data = data
        originalSize = CGSize(width: width, height: height)
        orientation = properties[kCGImagePropertyOrientation] as? Int32 ?? 1
        guard (1...8).contains(orientation) else { throw AppError.damagedItem }
        size = orientation >= 5 ? CGSize(width: height, height: width) : originalSize
        // Keep one upright bitmap for editing and rendering ordinary screenshots.
        // For larger images decode at full resolution only at export.
        if orientation == 1, max(width, height) <= 8_192, width * height * bytesPerPixel <= 64 * 1024 * 1024 {
            bitmap = try decode()
        }
    }

    func preview() throws -> CGImage {
        if let bitmap { return bitmap }
        guard let image = data.thumbnail(maxPixels: 2_400) else { throw AppError.damagedItem }
        return image
    }

    func output(_ edits: ImageEdits) async throws -> Capture {
        guard !edits.isEmpty else { throw AppError("Crop the image or cover an area first.") }
        let png = try render(.edit(edits))
        try Task.checkCancellation()
        let format = Format(type: NSPasteboard.PasteboardType.png.rawValue, data: png)
        return Capture.describe(Payload(items: [[format]]), source: .local)
    }

    // Quartz draws from the bottom left. Do not silently drop an invalid cover.
    private func drawingRect(_ rect: CGRect) throws -> CGRect {
        guard rect.size.width > 0, rect.size.height > 0,
              CGRect(origin: .zero, size: size).contains(rect), rect == rect.integral else {
            throw AppError("Select an area within the image.")
        }
        return CGRect(x: rect.minX, y: size.height - rect.maxY, width: rect.width, height: rect.height)
    }

    fileprivate enum Change { case rotate(ImageRotation), edit(ImageEdits) }

    private func decode() throws -> CGImage {
        if let bitmap { return bitmap }
        let options = [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let original = CGImageSourceCreateImageAtIndex(source, 0, options),
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete,
              CGSize(width: original.width, height: original.height) == originalSize else { throw AppError.damagedItem }
        return original
    }

    // Always draw the source pixels into a new bitmap. Only the flattened PNG
    // goes to the clipboard, without the original image or its other formats.
    fileprivate func render(_ change: Change) throws -> Data {
        try Task.checkCancellation()
        let original = try decode()
        try Task.checkCancellation()
        let image = CIImage(cgImage: original)
        var transform = image.orientationTransform(forExifOrientation: orientation)
        var bounds = CGRect(origin: .zero, size: size)
        var covers: [CGRect] = []
        switch change {
        case .rotate(let direction):
            let upright = image.transformed(by: transform)
            let turn = upright.orientationTransform(for: direction == .right ? .right : .left)
            transform = transform.concatenating(turn)
            bounds = CGRect(x: 0, y: 0, width: size.height, height: size.width)
        case .edit(let edits):
            if let crop = edits.crop { bounds = try drawingRect(crop) }
            covers = try edits.covers.map(drawingRect)
        }
        // AppKit can copy floating-point TIFFs. PNG needs the standard range of the profile.
        let space: CGColorSpace?
        if let rgb = original.colorSpace, rgb.model == .rgb {
            space = CGColorSpaceCreateCopyWithStandardRange(rgb)
        } else {
            space = CGColorSpace(name: CGColorSpace.sRGB)
        }
        guard let space, let context = CGContext(data: nil, width: Int(bounds.width),
                height: Int(bounds.height), bitsPerComponent: bits, bytesPerRow: 0,
                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw AppError("Could not prepare the edited image.")
        }
        context.interpolationQuality = .none
        context.setShouldAntialias(false)
        context.translateBy(x: -bounds.minX, y: -bounds.minY)
        context.saveGState()
        context.concatenate(transform)
        context.draw(original, in: image.extent)
        context.restoreGState()
        context.setBlendMode(.copy)
        context.setFillColor(red: 0, green: 0, blue: 0, alpha: 1)
        for cover in covers { context.fill(cover) }
        try Task.checkCancellation()
        let result = NSMutableData()
        guard let output = context.makeImage(),
              let destination = CGImageDestinationCreateWithData(result, UTType.png.identifier as CFString, 1, nil) else {
            throw AppError("Could not prepare a PNG.")
        }
        CGImageDestinationAddImage(destination, output, nil)
        guard CGImageDestinationFinalize(destination) else { throw AppError("Could not save the edited image.") }
        guard result.length <= Capture.maximumBytes else { throw AppError("The edited PNG exceeds 64 MiB.") }
        return result as Data
    }
}

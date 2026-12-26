import AppKit
import CoreImage
import ImageIO
import UniformTypeIdentifiers

enum ImageRotation {
    case left, right

    // Decode and encode away from the shelf. Never save a scaled preview or just
    // the first frame of an animation in place of the original.
    func apply(to payload: Payload) async throws -> Data {
        guard payload.items.count == 1, let data = payload.imageData,
              let source = CGImageSourceCreateWithData(data as CFData, nil) else { throw AppError.damagedItem }
        guard CGImageSourceGetCount(source) == 1 else {
            throw AppError("Rotation is available for single images only.")
        }
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int, width > 0,
              let height = properties[kCGImagePropertyPixelHeight] as? Int, height > 0 else {
            throw AppError.damagedItem
        }
        // A highly compressed image can be much larger than the clipboard limit in memory.
        let bits = (properties[kCGImagePropertyDepth] as? Int ?? 8) > 8 ? 16 : 8
        let bytesPerPixel = bits == 16 ? 8 : 4
        guard width <= 256 * 1024 * 1024 / bytesPerPixel / height else {
            throw AppError("This image is too large to rotate at full resolution.")
        }
        let decode = [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
        guard let original = CGImageSourceCreateImageAtIndex(source, 0, decode),
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete,
              original.width == width, original.height == height else { throw AppError.damagedItem }
        try Task.checkCancellation()
        let image = CIImage(cgImage: original)
        let exif = properties[kCGImagePropertyOrientation] as? Int32 ?? 1
        let normalize = image.orientationTransform(forExifOrientation: exif)
        let upright = image.transformed(by: normalize)
        let turn = upright.orientationTransform(for: self == .right ? .right : .left)
        // AppKit can copy floating-point TIFFs. PNG needs the standard range of the profile.
        let space: CGColorSpace?
        if let rgb = original.colorSpace, rgb.model == .rgb {
            space = CGColorSpaceCreateCopyWithStandardRange(rgb)
        } else {
            space = CGColorSpace(name: CGColorSpace.sRGB)
        }
        guard let space, let context = CGContext(data: nil, width: Int(upright.extent.height),
                height: Int(upright.extent.width), bitsPerComponent: bits, bytesPerRow: 0,
                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw AppError("This image could not be rotated.")
        }
        context.interpolationQuality = .none
        context.concatenate(normalize.concatenating(turn))
        context.draw(original, in: image.extent)
        try Task.checkCancellation()
        let result = NSMutableData()
        guard let output = context.makeImage(),
              let destination = CGImageDestinationCreateWithData(result, UTType.png.identifier as CFString, 1, nil) else {
            throw AppError("This image could not be rotated.")
        }
        CGImageDestinationAddImage(destination, output, nil)
        guard CGImageDestinationFinalize(destination) else { throw AppError("Could not save the rotated image.") }
        guard result.length <= Capture.maximumBytes else { throw AppError("The rotated PNG exceeds 64 MiB.") }
        return result as Data
    }
}

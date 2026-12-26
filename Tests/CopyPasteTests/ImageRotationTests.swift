import AppKit
import Testing
import UniformTypeIdentifiers
@testable import CopyPaste

// Six pixels in two rows. The last one is transparent.
private func rotationSample(width: Int = 3, frames: Int = 1, orientation: Int = 1, bits: Int = 8) throws -> Payload {
    let context = try #require(CGContext(data: nil, width: width, height: 2, bitsPerComponent: bits,
                                       bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                       bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    for i in 0..<5 {
        context.setFillColor(red: CGFloat(i + 1) / 5, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(x: i % 3, y: 1 - i / 3, width: 1, height: 1))
    }
    let image = try #require(context.makeImage())
    let data = NSMutableData()
    let destination = try #require(CGImageDestinationCreateWithData(data, UTType.tiff.identifier as CFString, frames, nil))
    for _ in 0..<frames {
        CGImageDestinationAddImage(destination, image, [kCGImagePropertyOrientation: orientation] as CFDictionary)
    }
    try #require(CGImageDestinationFinalize(destination))
    return Payload(items: [[Format(type: NSPasteboard.PasteboardType.tiff.rawValue, data: data as Data)]])
}

private func redValues(_ png: Data) throws -> [[Int]] {
    let source = try #require(CGImageSourceCreateWithData(png as CFData, nil))
    let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
    let context = try #require(CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                       bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                       bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    let pixels = try #require(context.data?.assumingMemoryBound(to: UInt8.self))
    return (0..<image.height).map { row in
        (0..<image.width).map { col in
            let offset = row * context.bytesPerRow + col * 4
            return pixels[offset + 3] == 0 ? 0 : Int(pixels[offset]) / 51
        }
    }
}

@Test func rotationKeepsPixelsTransparencyAndExifOrientation() async throws {
    let image = try rotationSample()
    let left = try await ImageRotation.left.apply(to: image)
    let right = try await ImageRotation.right.apply(to: image)
    #expect(try redValues(left) == [[3, 0], [2, 5], [1, 4]])
    #expect(try redValues(right) == [[4, 1], [5, 2], [0, 3]])
    let oriented = try rotationSample(orientation: 6)
    let upright = try await ImageRotation.left.apply(to: oriented)
    #expect(try redValues(upright) == [[1, 2, 3], [4, 5, 0]])
    let mirrored = try rotationSample(orientation: 2, bits: 16)
    let turned = try await ImageRotation.right.apply(to: mirrored)
    #expect(turned.properties?[kCGImagePropertyDepth] as? Int == 16)
    #expect(try redValues(turned) == [[0, 3], [5, 2], [4, 1]])
}

@Test func imagePreviewsKeepSmallImagesUprightAndLimitTheLongestSide() throws {
    let small = try #require(try rotationSample().imageData?.thumbnail(maxPixels: 540))
    #expect(small.width == 3 && small.height == 2)
    let exif = try #require(try rotationSample(orientation: 6).imageData?.thumbnail(maxPixels: 540))
    #expect(exif.width == 2 && exif.height == 3)
    let wide = try #require(try rotationSample(width: 30).imageData?.thumbnail(maxPixels: 15))
    #expect(wide.width == 15 && wide.height == 1)
}

@MainActor @Test func oversizedPreviewsLoadMoreDetailOnlyForZoom() async throws {
    try await withAsyncHistory { history in
        history.indexImages = false
        let payload = try rotationSample(width: 4_800)
        let id = try #require(history.add(.describe(payload, source: .local)))
        let original = try #require(history.library.clips[id])
        let preview = try #require(await history.imagePreview.preview(for: original))
        #expect(preview.image.width == 1_600)
        let zoom = try #require(preview.loadDetail)
        let detail = try #require(await zoom())
        #expect(detail.width == 4_096)
        #expect(try history.store.payload(id) == payload)

        let small = try rotationSample()
        try #require(history.replace(id, with: .describe(small, source: .local)))
        #expect(await zoom() == nil)
        let replacement = try #require(history.library.clips[id])
        let current = try #require(await history.imagePreview.preview(for: replacement))
        #expect(current.image.width == 3 && current.loadDetail == nil)

        let sideways = try rotationSample(width: 3_200, orientation: 6)
        try #require(history.replace(id, with: .describe(sideways, source: .local)))
        let oriented = try #require(history.library.clips[id])
        let photo = try #require(await history.imagePreview.preview(for: oriented))
        #expect(photo.image.height == 1_600)
        #expect(await photo.loadDetail?()?.height == 3_200)
    }
}

@MainActor @Test func rotationDoesNotShrinkWideImagesAndUndoRestoresTheOriginal() async throws {
    try await withAsyncHistory { history in
        history.indexImages = false
        let payload = try rotationSample(width: 20_000)
        let id = try #require(history.add(.describe(payload, source: .local)))
        let original = history.library
        let version = history.board.changeCount
        await history.rotate(id, .right)
        let rotated = try history.store.payload(id)
        #expect(rotated.items.first?.first?.type == NSPasteboard.PasteboardType.png.rawValue)
        #expect(rotated.imageData?.properties?[kCGImagePropertyPixelWidth] as? Int == 2)
        #expect(rotated.imageData?.properties?[kCGImagePropertyPixelHeight] as? Int == 20_000)
        history.undo()
        #expect(history.library == original)
        #expect(try history.store.payload(id) == payload)
        history.redo()
        #expect(try history.store.payload(id) == rotated)
        #expect(history.board.changeCount == version)
    }
}

@MainActor @Test func thumbnailRequestsCannotRestoreAnOldOrDeletedImage() async throws {
    try await withAsyncHistory { history in
        history.indexImages = false
        let payload = try rotationSample()
        let id = try #require(history.add(.describe(payload, source: .local)))
        let original = try #require(history.library.clips[id])
        let first = try #require(await history.thumbnail(for: original))
        #expect(first.size.width > first.size.height)

        await history.rotate(id, .right)
        let turned = try #require(history.library.clips[id])
        #expect(history.cachedThumbnail(for: turned) == nil)
        let second = try #require(await history.thumbnail(for: turned))
        #expect(second.size.width < second.size.height)
        #expect(await history.thumbnail(for: original) == nil)
        #expect(history.cachedThumbnail(for: turned) === second)

        history.undo()
        #expect(await history.thumbnail(for: turned) == nil)
        let restored = try #require(await history.thumbnail(for: original))
        #expect(restored.size == first.size)
        history.change { $0.delete([id]) }
        #expect(history.cachedThumbnail(for: original) == nil)
        #expect(await history.thumbnail(for: original) == nil)
    }
}

@MainActor @Test func rotationRejectsMultiPageAndUnreadableImagesWithoutReplacingThem() async throws {
    try await withAsyncHistory { history in
        history.indexImages = false
        let invalid = Payload(items: [[Format(type: NSPasteboard.PasteboardType.png.rawValue, data: Data([1]))]])
        for payload in [try rotationSample(frames: 2), invalid] {
            let id = try #require(history.add(.describe(payload, source: .local)))
            history.notice = nil
            await history.rotate(id, .left)
            #expect(history.notice != nil && history.rotating == nil)
            #expect(try history.store.payload(id) == payload)
            #expect(!history.canUndo)
        }
    }
}

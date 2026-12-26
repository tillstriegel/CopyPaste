import SwiftUI

struct ImagePreview {
    let image: CGImage
    let loadDetail: (@Sendable () async -> CGImage?)?
}

// Read and resize one image at a time. Full previews have their own worker
// so the selected item never waits for a row of smaller thumbnails.
actor ClipImageLoader {
    private let store: Store
    private let maxPixels: Int

    init(store: Store, maxPixels: Int) {
        self.store = store
        self.maxPixels = maxPixels
    }

    private func data(for clip: Clip) -> Data? {
        guard !Task.isCancelled, let data = try? store.payload(for: clip).imageData,
              !Task.isCancelled else { return nil }
        return data
    }

    func image(for clip: Clip) -> CGImage? {
        data(for: clip)?.thumbnail(maxPixels: maxPixels)
    }

    func preview(for clip: Clip) -> ImagePreview? {
        guard let data = data(for: clip) else { return nil }
        // Scaling and applying a camera's orientation both need a new bitmap.
        // Render enough pixels for the shelf until the user actually zooms in.
        let fit = 1_600
        if let info = data.properties,
           let width = info[kCGImagePropertyPixelWidth] as? Int,
           let height = info[kCGImagePropertyPixelHeight] as? Int,
           min(maxPixels, max(width, height)) > fit,
           max(width, height) > maxPixels || (info[kCGImagePropertyOrientation] as? Int ?? 1) != 1 {
            guard let image = data.thumbnail(maxPixels: fit) else { return nil }
            return ImagePreview(image: image, loadDetail: { await self.image(for: clip) })
        }
        guard let image = data.thumbnail(maxPixels: maxPixels) else { return nil }
        return ImagePreview(image: image, loadDetail: nil)
    }
}

struct ClipThumbnail: View {
    let clip: Clip
    let history: History
    @State private var displayed: (fingerprint: Data, image: NSImage)?

    private var image: NSImage? {
        if let displayed, displayed.fingerprint == clip.fingerprint { return displayed.image }
        return history.cachedThumbnail(for: clip)
    }

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().scaledToFit()
            } else {
                Image(systemName: "photo").foregroundStyle(.secondary)
                    .task(id: clip.fingerprint) {
                        if let image = await history.thumbnail(for: clip), !Task.isCancelled {
                            displayed = (clip.fingerprint, image)
                        }
                    }
            }
        }
        .onDisappear { displayed = nil }
    }
}

import SwiftUI

// Read and resize one image at a time. Full previews have their own worker
// so the selected item never waits for a row of smaller thumbnails.
actor ClipImageLoader {
    private let store: Store
    private let maxPixels: Int

    init(store: Store, maxPixels: Int) {
        self.store = store
        self.maxPixels = maxPixels
    }

    func image(for clip: Clip) -> CGImage? {
        guard !Task.isCancelled, let data = try? store.payload(for: clip).imageData,
              !Task.isCancelled else { return nil }
        return data.thumbnail(maxPixels: maxPixels)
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

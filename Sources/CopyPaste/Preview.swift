import AppKit
import SwiftUI
import PDFKit
import Vision

extension AppController {
    func showPreview(_ id: UUID) {
        guard let screen = panel.screen, let clip = history.library.clips[id] else { return }
        history.select(id)
        let available = screen.visibleFrame
        let width = min(690, available.width - 40)
        let height = min(490, max(200, available.maxY - panel.frame.maxY - 30))
        let rect = NSRect(x: available.midX - width / 2, y: available.maxY - height - 12, width: width, height: height)
        let window = ShelfPanel()
        window.setFrame(rect, display: true)
        window.title = clip.label
        window.contentView = NSHostingView(rootView: ClipPreview(history: history, app: self))
        preview?.orderOut(nil)
        preview = window
        window.orderFrontRegardless()
    }

    func closePreview() {
        guard let preview else { return }
        preview.orderOut(nil)
        self.preview = nil
        panel.makeKeyAndOrderFront(nil)
    }

    func rotate(_ id: UUID) {
        guard let image = try? history.store.payload(id).imageData?.thumbnail(maxPixels: 16384),
              let context = CGContext(data: nil, width: image.height, height: image.width,
                                      bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        context.translateBy(x: 0, y: CGFloat(image.width))
        context.rotate(by: -.pi / 2)
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard let result = context.makeImage(),
              let data = NSBitmapImageRep(cgImage: result).representation(using: .png, properties: [:]) else { return }
        let payload = Payload(items: [[Format(type: NSPasteboard.PasteboardType.png.rawValue, data: data)]])
        history.replace(id, with: Capture.describe(payload, source: .local))
    }

    func recognize(_ id: UUID) {
        guard let capture = try? history.capture(id), let data = capture.payload.imageData else { return }
        history.notice = "Reading text on this Mac…"
        let fingerprint = capture.clip.fingerprint
        DispatchQueue.global(qos: .userInitiated).async {
            let request = VNRecognizeTextRequest()
            request.automaticallyDetectsLanguage = true
            let handler = VNImageRequestHandler(data: data)
            try? handler.perform([request])
            let text = request.results?.compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n") ?? ""
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.history.notice = nil
                guard self.history.library.clips[id]?.fingerprint == fingerprint else { return }
                guard !text.isEmpty else { self.history.notice = "No text found in this image."; return }
                self.history.change { $0.clips[id]?.recognizedText = text }
                if let new = self.history.add(.text(text), to: self.history.project) {
                    self.history.filter = Filter()
                    self.history.select(new)
                    self.history.notice = "Saved the extracted text as a new item."
                }
            }
        }
    }
}

struct ClipPreview: View {
    @ObservedObject var history: History
    let app: AppController

    var body: some View {
        VStack(spacing: 12) {
            if let id = history.cursor, let capture = try? history.capture(id) {
                let clip = capture.clip
                HStack {
                    Label(clip.label, systemImage: clip.kind.symbol).font(.headline).lineLimit(1)
                    Spacer()
                    if clip.canPasteText { Button("Edit…") { app.editText(id) } }
                    if clip.kind == .image {
                        Button("Rotate") { app.rotate(id) }
                        Button("Extract Text") { app.recognize(id) }
                    }
                    Button(DirectPaste.enabled ? "Paste" : "Copy") { app.paste([id]) }
                    Button { app.closePreview() } label: { Image(systemName: "xmark.circle") }.buttonStyle(.plain)
                }
                Group {
                    if let image = capture.payload.imageData?.thumbnail(maxPixels: 2400) {
                        Image(decorative: image, scale: 1).resizable().scaledToFit()
                    } else if let pdf = capture.payload.pasteboardItems.first?.data(forType: .pdf) {
                        DocumentPreview(data: pdf)
                    } else if clip.kind == .file {
                        ScrollView {
                            ForEach(capture.payload.pasteboardItems.indices, id: \.self) { i in
                                if let string = capture.payload.pasteboardItems[i].string(forType: .fileURL),
                                   let url = URL(string: string) {
                                    Label(url.path, systemImage: "doc").frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                        }.padding()
                    } else {
                        ScrollView {
                            Text(AttributedString(capture.attributedText)).font(.system(size: 16))
                                .frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled).padding()
                        }
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
                HStack {
                    Text(clip.source.name)
                    Text(clip.date.formatted())
                    Spacer()
                    Text(clip.detail)
                }.font(.caption).foregroundStyle(.secondary)
            }
        }.padding().background(Glass()).clipShape(RoundedRectangle(cornerRadius: 18))
    }
}

struct DocumentPreview: NSViewRepresentable {
    let data: Data
    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        return view
    }
    func updateNSView(_ view: PDFView, context: Context) {
        view.document = PDFDocument(data: data)
    }
}

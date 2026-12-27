import SwiftUI
import PDFKit

struct MediaPreview: View {
    enum Media {
        case image(ImagePreview)
        case pdf(PDFDocument)

        var title: String {
            switch self {
            case .image: "Image"
            case .pdf: "PDF"
            }
        }
    }

    let media: Media
    let text: String
    let search: SearchQuery
    let copyText: (String) -> Bool
    let copyAll: () -> Void

    @State private var showText = false
    @State private var zoom: CGFloat = 1
    @State private var detail: CGImage?
    @GestureState private var magnification: CGFloat = 1

    private var scale: CGFloat { min(8, max(1, zoom * magnification)) }

    var body: some View {
        VStack(spacing: 0) {
            if showText && !text.isEmpty {
                SearchableText(text: .preview(text), search: search, rich: false, copyText: copyText)
                    .id(text)
            } else {
                switch media {
                case .image(let preview):
                    picture(detail ?? preview.image)
                        .task(id: zoom > 1) {
                            guard zoom > 1, detail == nil, let load = preview.loadDetail else { return }
                            let image = await load()
                            if !Task.isCancelled { detail = image }
                        }
                case .pdf(let document): DocumentPreview(document: document, copyText: copyText)
                }
            }
            Divider()
            HStack(spacing: 8) {
                if !text.isEmpty {
                    Picker("Preview", selection: $showText) {
                        Text(media.title).tag(false)
                        Text("Text").tag(true)
                    }
                    .labelsHidden().pickerStyle(.segmented).fixedSize()
                    .help("Switch between the original and its text")
                }
                Spacer()
                if showText {
                    Button("Copy All Text", action: copyAll)
                } else if case .pdf(let document) = media {
                    Text("\(document.pageCount) \(document.pageCount == 1 ? "page" : "pages")").foregroundStyle(.secondary)
                } else {
                    Button { zoom = max(1, zoom / 2) } label: { Image(systemName: "minus.magnifyingglass") }
                        .disabled(zoom <= 1).help("Zoom out").accessibilityLabel("Zoom out")
                    Button("Fit") { zoom = 1 }
                        .disabled(zoom == 1).help("Fit image to preview")
                    Button { zoom = min(8, zoom * 2) } label: { Image(systemName: "plus.magnifyingglass") }
                        .disabled(zoom >= 8).help("Zoom in").accessibilityLabel("Zoom in")
                }
            }
            .controlSize(.small).padding(.horizontal, 10).frame(height: 36)
        }
        .onChange(of: search.firstMatch(in: text) != nil, initial: true) { _, matched in
            showText = matched
        }
    }

    private func picture(_ image: CGImage) -> some View {
        GeometryReader { area in
            let width = CGFloat(image.width)
            let height = CGFloat(image.height)
            let fit = min(area.size.width / width, area.size.height / height)
            ScrollView([.horizontal, .vertical]) {
                Image(decorative: image, scale: 1).resizable()
                    .frame(width: width * fit * scale, height: height * fit * scale)
                    .frame(minWidth: area.size.width, minHeight: area.size.height)
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) { zoom = zoom > 1 ? 1 : 2 }
                    .accessibilityLabel("Image preview")
            }
            .defaultScrollAnchor(.center)
            .gesture(MagnifyGesture()
                .updating($magnification) { value, state, _ in state = value.magnification }
                .onEnded { value in zoom = min(8, max(1, zoom * value.magnification)) })
        }
    }
}

final class ClipPDFView: PDFView {
    var copyText: ((String) -> Bool)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        (window as? ShelfPanel)?.pdfPreview = self
    }

    override func copy(_ sender: Any?) { _ = copySelection() }

    func copySelection() -> Bool {
        guard document?.allowsCopying == true, let text = currentSelection?.string, !text.isEmpty else { return false }
        return copyText?(text) == true
    }
}

private struct DocumentPreview: NSViewRepresentable {
    let document: PDFDocument
    let copyText: (String) -> Bool

    func makeNSView(context: Context) -> ClipPDFView {
        let view = ClipPDFView()
        view.autoScales = true
        view.copyText = copyText
        view.document = document
        return view
    }

    func updateNSView(_ view: ClipPDFView, context: Context) {}
}

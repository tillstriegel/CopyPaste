import SwiftUI

struct ImagePreview: View {
    let image: CGImage
    let text: String
    let search: SearchQuery
    let copyText: (String) -> Bool
    let copyAll: () -> Void

    @State private var showText = false
    @State private var zoom: CGFloat = 1
    @GestureState private var magnification: CGFloat = 1

    private var scale: CGFloat { min(8, max(1, zoom * magnification)) }

    var body: some View {
        VStack(spacing: 0) {
            if showText && !text.isEmpty {
                SearchableText(text: .preview(text), search: search, rich: false, copyText: copyText)
            } else {
                picture
            }
            Divider()
            HStack(spacing: 8) {
                if !text.isEmpty {
                    Picker("Preview", selection: $showText) {
                        Text("Image").tag(false)
                        Text("Text").tag(true)
                    }
                    .labelsHidden().pickerStyle(.segmented).fixedSize()
                    .help("Switch between the image and its recognized text")
                }
                Spacer()
                if showText {
                    Button("Copy All Text", action: copyAll)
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

    private var picture: some View {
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

import SwiftUI

struct SelectionPreview: View {
    @ObservedObject var history: History
    let app: AppController
    @State private var showItems = false

    var body: some View {
        let ids = history.selected
        let clips = ids.compactMap { history.library.clips[$0] }
        let textOnly = clips.allSatisfy(\.canPasteText)
        HStack {
            Label("\(ids.count) items", systemImage: "square.stack").font(.headline)
            Spacer()
            if textOnly {
                Picker("Preview", selection: $showItems) {
                    Text("Plain Text").tag(false)
                    Text("Items").tag(true)
                }
                .labelsHidden().pickerStyle(.segmented).fixedSize()
                Spacer()
            }
            Button(history.directPasteEnabled ? "Paste All" : "Copy All") {
                app.paste(ids, plain: history.plainByDefault, copyOnly: !history.directPasteEnabled)
            }
            Button { app.closePreview() } label: { Image(systemName: "xmark.circle") }
                .buttonStyle(.plain).accessibilityLabel("Close preview").help("Close preview  Esc")
        }
        Group {
            if textOnly && !showItems {
                CombinedText(history: history, clips: clips)
                    .id(ids).id(clips.map(\.fingerprint))
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(clips.indices, id: \.self) { index in
                            if index > 0 { Divider() }
                            row(clips[index], number: index + 1)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        HStack {
            Text(textOnly && !showItems ? "One line break between items" : "Items in paste order")
                .font(.caption).foregroundStyle(.secondary)
            Spacer()
            if history.canUsePasteSpecial {
                Button("Paste Special…") { app.showPasteSpecial(ids) }
                    .controlSize(.small).help("Edit or reorder this selection  ⌥↩")
            }
        }
    }

    private func row(_ clip: Clip, number: Int) -> some View {
        HStack(spacing: 12) {
            Text(number.formatted()).monospacedDigit().foregroundStyle(.secondary)
                .frame(minWidth: 24, alignment: .trailing)
            Group {
                if clip.kind == .image {
                    ClipThumbnail(clip: clip, history: history)
                } else if let color = clip.color {
                    color.swatch.clipShape(RoundedRectangle(cornerRadius: 6))
                } else {
                    Image(systemName: clip.kind.symbol).font(.title2).foregroundStyle(.secondary)
                }
            }.frame(width: 42, height: 36)
            VStack(alignment: .leading, spacing: 3) {
                Text(clip.text.isEmpty ? clip.label : String(clip.text.prefix(180)))
                    .lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                Text("\(clip.source.name) · \(clip.detail)").lineLimit(1)
                    .font(.caption).foregroundStyle(.secondary)
            }
            Button { history.select(clip.id, toggle: true) } label: {
                Image(systemName: "minus.circle").frame(width: 24, height: 24)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Deselect item \(number)").help("Remove from this selection")
        }.padding(.horizontal, 12).padding(.vertical, 10)
    }
}

private struct CombinedText: View {
    let history: History
    let clips: [Clip]
    @State private var text: NSAttributedString?
    @State private var error: String?

    var body: some View {
        Group {
            if let text {
                SearchableText(text: text, search: history.filter.search, rich: false) { selection in
                    history.write(clips.map(\.id), plain: true, copyOnly: true, asText: selection) != nil
                }
            } else if let error {
                Text(error).foregroundStyle(.secondary).padding()
            } else {
                ProgressView().controlSize(.small).accessibilityLabel("Reading selection")
            }
        }
        .task {
            do {
                let value = try await history.reader.combinedText(for: clips)
                if !Task.isCancelled { text = .preview(value) }
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
    }
}

extension ClipReader {
    // Older copies can describe only the first item of a group. Check the
    // stored formats just as paste does, one item at a time.
    func combinedText(for clips: [Clip]) throws -> String {
        var remaining = Capture.maximumBytes
        let texts = try clips.map { clip in
            try autoreleasepool {
                let current = try capture(for: clip).clip
                guard current.canPasteText else {
                    throw AppError("This selection includes other formats. Choose Items to review it.")
                }
                remaining -= current.text.utf8.count
                guard remaining >= 0 else { throw Capture.oversizedSelection }
                return current.text
            }
        }
        return try Capture.joinedText(texts)
    }
}

import SwiftUI

struct ClipList: View {
    @ObservedObject var history: History
    let app: AppController

    var body: some View {
        GeometryReader { space in
            let hasPreview = space.size.width >= 760
            HStack(spacing: 14) {
                rows(height: space.size.height)
                    .frame(width: hasPreview ? (space.size.width * 0.44).rounded() : space.size.width)
                if hasPreview {
                    ClipPreview(history: history, app: app, embedded: true)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
    }

    private func rows(height: CGFloat) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 3) {
                    ForEach(history.results) { clip in
                        ClipRow(clip: clip, history: history, app: app)
                            .modifier(ClipActions(clip: clip, history: history, app: app))
                            .id(clip.id)
                    }
                }.padding(.trailing, 9)
            }
            .onAppear {
                if let id = history.cursor { proxy.scrollTo(id) }
            }
            .onChange(of: history.cursor) { _, id in
                if let id { proxy.scrollTo(id) }
            }
            .onChange(of: height) {
                if let id = history.cursor { proxy.scrollTo(id) }
            }
            .onChange(of: history.presentation) {
                if let first = history.results.first { proxy.scrollTo(first.id, anchor: .top) }
            }
        }
    }
}

struct ClipSummary: View {
    let clip: Clip
    let history: History
    let search: SearchQuery

    private var title: String {
        if !clip.title.isEmpty && (search.terms.isEmpty || search.firstMatch(in: clip.title) != nil) {
            return clip.title
        }
        let text = clip.supportsTextExtraction && !clip.recognizedText.isEmpty ? clip.recognizedText : clip.text
        if search.terms.isEmpty, let line = text.prefix(200).split(whereSeparator: \.isNewline).first {
            return String(line)
        }
        return text.isEmpty ? clip.label : text
    }

    var body: some View {
        HStack(spacing: 10) {
            if let color = clip.color {
                RoundedRectangle(cornerRadius: 7).fill(color.swatch).frame(width: 30, height: 30)
                    .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(.primary.opacity(0.2)))
            } else if clip.kind == .image {
                ClipThumbnail(clip: clip, history: history).frame(width: 30, height: 30)
                    .background(.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 5))
            } else if let icon = AppIcons.shared.icon(clip.source.bundleID) {
                Image(nsImage: icon).resizable().frame(width: 30, height: 30).accessibilityHidden(true)
            } else {
                Image(systemName: clip.kind.symbol).font(.title2).frame(width: 30).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 3) {
                MatchText(text: title, search: search, singleLine: true)
                    .font(.system(size: 14, weight: .medium))
                HStack(spacing: 6) {
                    Image(systemName: clip.kind.symbol).accessibilityHidden(true)
                    Text(clip.kind == .file && clip.text.contains("\n") ? clip.detail : clip.kind.rawValue)
                    Text("·")
                    Text(clip.source.name)
                    Text("·")
                    Text(clip.date, format: .relative(presentation: .named, unitsStyle: .abbreviated))
                }.font(.system(size: 11)).foregroundStyle(.secondary)
            }.lineLimit(1)
            Spacer(minLength: 0)
        }
    }
}

private struct ClipRow: View {
    let clip: Clip
    @ObservedObject var history: History
    let app: AppController
    @State private var hovered = false

    private var selected: Bool { history.selection.contains(clip.id) }

    var body: some View {
        HStack(spacing: 10) {
            ClipSummary(clip: clip, history: history, search: history.filter.search)
            QuickPasteBadge(clip: clip, history: history)
            PinMenu(clip: clip, history: history, app: app)
        }
        .padding(.horizontal, 12).frame(height: 52)
        .background(selected ? Color.accentColor.opacity(0.23) : Color.primary.opacity(hovered ? 0.09 : 0.035),
                    in: RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(history.cursor == clip.id ? Color.accentColor : .clear, lineWidth: 2)
                .allowsHitTesting(false)
        }
        .onHover { hovered = $0 }
    }
}

struct MatchText: View {
    let text: String
    let search: SearchQuery
    var singleLine = false

    var body: some View {
        Text(attributed)
    }

    private var attributed: AttributedString {
        var excerpt = search.excerpt(in: text, limit: singleLine ? 180 : 800, context: singleLine ? 12 : 24)
        if singleLine || !search.terms.isEmpty {
            excerpt = excerpt.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\r", with: " ")
        }
        var result = AttributedString(excerpt)
        for match in search.matchRanges(in: excerpt) {
            if let range = Range(match, in: result) {
                result[range][AttributeScopes.SwiftUIAttributes.BackgroundColorAttribute.self] = .yellow
                result[range][AttributeScopes.SwiftUIAttributes.ForegroundColorAttribute.self] = .black
            }
        }
        return result
    }
}

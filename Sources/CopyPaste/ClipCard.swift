import AppKit
import SwiftUI

struct ClipCard: View {
    let clip: Clip
    @ObservedObject var history: History
    let app: AppController
    let size: CGSize
    @State private var hovered = false

    private var selected: Bool { history.selection.contains(clip.id) }
    private var compact: Bool { history.layout == .compact }
    private var tint: Color {
        switch clip.kind {
        case .text: return Color(red: 0.18, green: 0.40, blue: 0.79)
        case .rich: return Color(red: 0.52, green: 0.32, blue: 0.77)
        case .link: return Color(red: 0.01, green: 0.51, blue: 0.52)
        case .image: return Color(red: 0.76, green: 0.25, blue: 0.44)
        case .pdf: return .red
        case .file: return Color(red: 0.74, green: 0.39, blue: 0.10)
        case .color: return .indigo
        case .other: return .gray
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).clipped()
            if !compact { metadata }
        }
        .frame(width: size.width, height: size.height)
        .background(Color(nsColor: .textBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .shadow(color: .black.opacity(0.14), radius: 4, y: 2)
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(selected ? Color.accentColor : Color.primary.opacity(hovered ? 0.18 : 0), lineWidth: 3)
                .padding(-5)
                .allowsHitTesting(false)
        }
        .onHover { hovered = $0 }
        .modifier(ClipActions(clip: clip, history: history, app: app))
    }

    private var header: some View {
        HStack(spacing: 8) {
            if let icon = AppIcons.shared.icon(clip.source.bundleID) {
                Image(nsImage: icon).resizable().frame(width: compact ? 22 : 32, height: compact ? 22 : 32)
            } else {
                Image(systemName: clip.kind.symbol).font(.system(size: 18))
            }
            VStack(alignment: .leading, spacing: 1) {
                MatchText(text: clip.label, search: history.filter.search, singleLine: true)
                    .font(.system(size: compact ? 13 : 15, weight: .semibold)).lineLimit(1)
                if !compact {
                    TimelineView(.periodic(from: .now, by: 60)) { _ in
                        Text(clip.date.formatted(.relative(presentation: .named, unitsStyle: .abbreviated)))
                            .font(.system(size: 11)).opacity(0.9).lineLimit(1)
                    }
                }
            }
            Spacer(minLength: 0)
            if compact { QuickPasteBadge(clip: clip, history: history) }
            PinMenu(clip: clip, history: history, app: app)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 12).frame(height: compact ? 36 : 54)
        .background(tint.gradient)
        .help("\(clip.source.name) • \(clip.date.formatted())")
    }

    @ViewBuilder private var content: some View {
        if clip.kind == .image, let thumbnail = history.thumbnail(clip.id) {
            Image(nsImage: thumbnail).resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .bottomLeading) {
                    if history.filter.search.firstMatch(in: clip.recognizedText) != nil {
                        MatchText(text: clip.recognizedText, search: history.filter.search)
                            .font(.callout).lineLimit(2).padding(6)
                            .frame(maxWidth: .infinity, alignment: .leading).background(.regularMaterial)
                    }
                }
        } else if let color = clip.color {
            color.swatch
        } else if [.file, .pdf, .other].contains(clip.kind) {
            VStack(spacing: 7) {
                Image(systemName: clip.kind.symbol).font(.system(size: compact ? 20 : 39)).foregroundStyle(tint)
                let text = clip.kind == .pdf && !clip.recognizedText.isEmpty ? clip.recognizedText : clip.text
                MatchText(text: text.isEmpty ? clip.kind.rawValue : text, search: history.filter.search)
                    .lineLimit(2).truncationMode(.middle).multilineTextAlignment(.center)
            }.padding(8).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(alignment: .leading, spacing: 7) {
                if clip.kind == .link && !compact {
                    Label(clip.detail, systemImage: "globe").foregroundStyle(tint)
                        .font(.system(size: 15, weight: .semibold)).lineLimit(1)
                }
                MatchText(text: clip.text, search: history.filter.search)
                    .font(.system(size: compact ? 13 : (clip.text.utf8.count < 45 ? 21 : 14),
                                  weight: .regular, design: .default))
                    .lineSpacing(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }.padding(compact ? 10 : 14)
        }
    }

    private var metadata: some View {
        HStack(spacing: 5) {
            ForEach(history.library.projects.filter { $0.members.contains(clip.id) }.prefix(3)) { project in
                Circle().fill(Palette.color(project.color)).frame(width: 8, height: 8).help(project.name)
            }
            Text(clip.detail).lineLimit(1)
            Spacer()
            QuickPasteBadge(clip: clip, history: history)
        }.font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
            .padding(.horizontal, 12).frame(height: 31)
    }

}

@MainActor
final class AppIcons {
    static let shared = AppIcons()
    private let cache = NSCache<NSString, NSImage>()

    func icon(_ bundle: String) -> NSImage? {
        if let icon = cache.object(forKey: bundle as NSString) { return icon }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) else { return nil }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        cache.setObject(icon, forKey: bundle as NSString)
        return icon
    }
}

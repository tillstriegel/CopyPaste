import SwiftUI
import Quartz

extension URL {
    var isLocalFileReference: Bool {
        guard isFileURL, let decoded = path(percentEncoded: true).removingPercentEncoding,
              decoded.hasPrefix("/"), !decoded.contains("\0") else { return false }
        let host = host?.lowercased() ?? ""
        return host.isEmpty || host == "localhost"
    }
}

// Show saved paths without asking the file system to open or resolve anything.
struct FilePreview: View {
    let urls: [URL]
    let search: SearchQuery
    let copyText: (String) -> Bool
    let copyPaths: (String) -> Void
    let inspect: (URL) -> Void
    @State private var showPaths = false

    private var paths: String { urls.map(\.path).joined(separator: "\n") }

    var body: some View {
        VStack(spacing: 0) {
            if showPaths {
                SearchableText(text: .preview(paths), search: search, rich: false, copyText: copyText)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(urls.indices, id: \.self) { i in
                            if i > 0 { Divider() }
                            row(urls[i])
                        }
                    }.padding(.horizontal, 12)
                }
            }
            Divider()
            HStack {
                Picker("Preview", selection: $showPaths) {
                    Text("Files").tag(false)
                    Text("Paths").tag(true)
                }.labelsHidden().pickerStyle(.segmented).fixedSize()
                Spacer()
                Button(urls.count == 1 ? "Copy Path" : "Copy All Paths") { copyPaths(paths) }
            }.controlSize(.small).padding(.horizontal, 10).frame(height: 36)
        }
    }

    private func row(_ url: URL) -> some View {
        HStack(spacing: 10) {
            Image(systemName: url.hasDirectoryPath ? "folder" : "doc").font(.title2).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 3) {
                MatchText(text: url.lastPathComponent, search: search, singleLine: true)
                    .fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                Text(url.deletingLastPathComponent().path).lineLimit(1).truncationMode(.middle)
                    .font(.caption).foregroundStyle(.secondary)
            }.help(url.path)
            Spacer(minLength: 0)
            if urls.count > 1 {
                Button { copyPaths(url.path) } label: { Image(systemName: "doc.on.doc") }
                    .help("Copy path").accessibilityLabel("Copy path for \(url.lastPathComponent)")
            }
            if url.isLocalFileReference {
                Button { inspect(url) } label: { Image(systemName: "eye") }
                    .help("Quick Look").accessibilityLabel("Quick Look at \(url.lastPathComponent)")
            }
        }
        .buttonStyle(.borderless).padding(.vertical, 10)
    }
}

struct FileInspection: View {
    let url: URL
    let back: () -> Void
    @State private var readable: Bool?

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button(action: back) { Label("Files", systemImage: "chevron.left") }
                Text(url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                Spacer()
            }.controlSize(.small).padding(.horizontal, 10).frame(height: 36)
            Divider()
            Group {
                if let readable {
                    if readable { QuickLookFile(url: url) }
                    else { Text("This file was moved, deleted or cannot be read.").foregroundStyle(.secondary) }
                } else { ProgressView().controlSize(.small) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .task {
            let available = await Self.canRead(url)
            if !Task.isCancelled { readable = available }
        }
    }

    // A user can request a file on a slow volume. Keep the shelf responsive.
    nonisolated static func canRead(_ url: URL) async -> Bool {
        url.isLocalFileReference && FileManager.default.isReadableFile(atPath: url.path)
    }
}

private struct QuickLookFile: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> NSView {
        guard let view = QLPreviewView(frame: .zero, style: .compact) else {
            return NSTextField(labelWithString: "Quick Look is unavailable.")
        }
        view.shouldCloseWithWindow = false
        view.previewItem = url as NSURL
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {}

    static func dismantleNSView(_ view: NSView, coordinator: ()) {
        (view as? QLPreviewView)?.close()
    }
}

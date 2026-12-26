import SwiftUI
import UniformTypeIdentifiers

struct ClipFormats {
    struct Entry {
        let name: String
        var count = 0
        var bytes = 0
    }

    let items: Int
    let bytes: Int
    let rows: [Entry]

    init(_ payload: Payload) {
        items = payload.items.count
        var entries: [String: Entry] = [:]
        for format in payload.items.joined() {
            let name = Self.name(of: format.type)
            entries[name, default: Entry(name: name)].count += 1
            entries[name]?.bytes += format.data.count
        }
        rows = entries.values.sorted { $0.bytes == $1.bytes ? $0.name < $1.name : $0.bytes > $1.bytes }
        bytes = rows.reduce(0) { $0 + $1.bytes }
    }

    private static func name(of type: String) -> String {
        switch NSPasteboard.PasteboardType(type) {
        case .string: "Plain text"
        case .rtf: "Rich text"
        case .rtfd: "Rich text with attachments"
        case .html: "HTML"
        case .png: "PNG"
        case .tiff: "TIFF"
        case .pdf: "PDF"
        case .fileURL: "File reference"
        case .URL: "URL"
        case .color: "Color"
        default:
            switch UTType(type) {
            case .jpeg: "JPEG"
            case .heic: "HEIC"
            case .gif: "GIF"
            case .webP: "WebP"
            case .svg: "SVG"
            case .utf16PlainText, .utf16ExternalPlainText: "Plain text"
            default: "Other app data"
            }
        }
    }
}

// Inspect one item at a time. Only the counts and sizes reach the view.
actor ClipFormatReader {
    func read(_ clip: Clip, from store: Store) throws -> ClipFormats {
        try Task.checkCancellation()
        let payload = try store.payload(for: clip)
        try Task.checkCancellation()
        return ClipFormats(payload)
    }
}

struct ClipDetails: View {
    let clip: Clip
    let history: History
    @State private var formats: ClipFormats?
    @State private var error: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 9) {
                Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 8) {
                    field("Source", clip.source.name)
                    field(clip.source == .local ? "Saved" : "Copied", date(clip.date))
                    field("Last pasted", clip.lastPasted.map(date) ?? "Not recorded")
                    let projects = history.library.projects.filter { $0.members.contains(clip.id) }
                    if !projects.isEmpty {
                        field("Projects", projects.map(\.name).joined(separator: ", "))
                    }
                }
                Divider().padding(.vertical, 3)
                if let formats {
                    sizeRow("Clipboard data", bytes: formats.bytes).fontWeight(.semibold)
                    ForEach(formats.rows, id: \.name) { row in
                        let label = row.count == 1 ? row.name : "\(row.name) × \(row.count.formatted())"
                        sizeRow(label, bytes: row.bytes)
                    }
                    if clip.kind == .file {
                        Text("File references count toward the total. The files themselves stay in place.")
                            .font(.callout).foregroundStyle(.secondary)
                    } else if formats.items > 1 {
                        Text("\(formats.items.formatted()) items copied together")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                } else if let error {
                    Text(error).foregroundStyle(.secondary)
                } else {
                    ProgressView().controlSize(.small).accessibilityLabel("Reading saved formats")
                }
            }
            .padding(16)
        }
        .task {
            do {
                let summary = try await history.formatReader.read(clip, from: history.store)
                if !Task.isCancelled { formats = summary }
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
    }

    private func field(_ label: String, _ value: String) -> some View {
        GridRow(alignment: .firstTextBaseline) {
            Text(label).foregroundStyle(.secondary).fixedSize()
            Text(value)
        }.accessibilityElement(children: .combine)
    }

    private func date(_ date: Date) -> String {
        date.formatted(date: .abbreviated, time: .standard)
    }

    private func sizeRow(_ label: String, bytes: Int) -> some View {
        HStack {
            Text(label)
            Spacer()
            Text(bytes == 0 ? "0 bytes" : ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file))
                .monospacedDigit().help("\(bytes.formatted()) \(bytes == 1 ? "byte" : "bytes")")
        }.accessibilityElement(children: .combine)
    }
}

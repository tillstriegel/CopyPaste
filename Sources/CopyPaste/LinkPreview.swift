import SwiftUI

// Inspect a saved address without opening the site or requesting a link preview.
struct LinkPreview: View {
    let address: String
    let link: LinkParts
    let search: SearchQuery
    let copyText: (String) -> Bool
    let copy: (String) -> Void
    @State private var showParts: Bool?

    var body: some View {
        GeometryReader { area in
            let roomy = area.size.height >= 260
            let parts = showParts ?? roomy
            let hideTitle = roomy ? "Hide Parts" : "Show Address"
            VStack(spacing: 0) {
                if roomy || !parts {
                    SearchableText(text: .preview(address), search: search, rich: false, copyText: copyText)
                        .frame(height: parts ? 96 : nil)
                }
                if parts {
                    if roomy { Divider() }
                    breakdown
                }
                Divider()
                HStack {
                    Button(parts ? hideTitle : "Show Parts") {
                        showParts = !parts
                    }
                    Spacer()
                    if let clean = link.cleanLink {
                        Button("Copy Clean Link") { copy(clean) }
                            .help("Copy without the parameters marked Tracking")
                    } else {
                        Button("Copy Host") { copy(link.host) }
                    }
                }
                .controlSize(.small).padding(.horizontal, 10).frame(height: 36)
            }
        }
    }

    private var breakdown: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                row("Host", value: link.host)
                if let port = link.port { row("Port", value: String(port)) }
                if !link.path.isEmpty { row("Path", value: link.path) }
                if let fragment = link.fragment { row("Fragment", value: fragment) }
                if !link.parameters.isEmpty {
                    Divider().padding(.vertical, 4)
                    Text("Query parameters").font(.caption.bold()).foregroundStyle(.secondary).frame(height: 24)
                    ForEach(link.parameters.indices, id: \.self) { i in
                        let parameter = link.parameters[i]
                        row(parameter.name.isEmpty ? "Unnamed" : parameter.name,
                            value: parameter.value, tracking: parameter.tracking)
                    }
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 5)
        }
    }

    private func row(_ name: String, value: String?, tracking: Bool = false) -> some View {
        HStack(spacing: 10) {
            MatchText(text: name, search: search, singleLine: true)
                .foregroundStyle(.secondary).frame(width: 110, alignment: .leading).help(name)
            if let value, !value.isEmpty {
                MatchText(text: value, search: search, singleLine: true)
                    .truncationMode(.middle).help(value)
            } else {
                Text(value == nil ? "Flag" : "Empty").italic().foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if tracking {
                Label("Tracking", systemImage: "minus.circle").font(.caption).foregroundStyle(.secondary)
                    .help("Copy Clean Link leaves out this parameter.")
            }
            if let value, !value.isEmpty {
                Button { copy(value) } label: { Image(systemName: "doc.on.doc") }
                    .buttonStyle(.borderless).help("Copy value").accessibilityLabel("Copy \(name)")
            }
        }
        .lineLimit(1).frame(height: 30)
    }
}

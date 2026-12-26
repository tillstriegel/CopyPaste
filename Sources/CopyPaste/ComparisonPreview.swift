import SwiftUI

struct ComparisonPreview: View {
    let history: History
    let app: AppController
    let clips: [Clip]

    private struct Contents {
        let text: [NSAttributedString]
        let comparison: TextComparison
    }

    @State private var contents: Contents?
    @State private var error: String?
    @State private var index = 0

    var body: some View {
        Group {
            if let contents {
                VStack(spacing: 0) {
                    navigation(contents)
                    Divider()
                    HStack(spacing: 0) {
                        pane(0, text: contents.text[0], ranges: contents.comparison.changes.map(\.first))
                        Divider()
                        pane(1, text: contents.text[1], ranges: contents.comparison.changes.map(\.second))
                    }
                }
            } else if let error {
                Text(error).foregroundStyle(.secondary).padding()
            } else {
                ProgressView().controlSize(.small).accessibilityLabel("Comparing text")
            }
        }
        .task {
            do {
                let texts = try await history.reader.selectionTexts(for: clips)
                guard texts.count == 2 else { return }
                let comparison = try await TextComparison(texts[0], texts[1])
                if !Task.isCancelled {
                    contents = Contents(text: texts.map(NSAttributedString.preview), comparison: comparison)
                }
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
    }

    private func navigation(_ contents: Contents) -> some View {
        let changes = contents.comparison.changes
        return HStack(spacing: 8) {
            if changes.isEmpty {
                Label("Same plain text", systemImage: "equal.circle")
            } else {
                Text(contents.comparison.grouped ? "Changed passage" : "Change \(index + 1) of \(changes.count)")
                    .monospacedDigit()
                if let note = note(for: changes[index], in: contents) {
                    Text(note).foregroundStyle(.secondary).lineLimit(1).help(note)
                }
            }
            Spacer()
            if changes.count > 1 {
                Button { move(true) } label: { Image(systemName: "chevron.up") }
                    .help("Previous change  ⌥↑").accessibilityLabel("Previous change")
                Button { move(false) } label: { Image(systemName: "chevron.down") }
                    .help("Next change  ⌥↓").accessibilityLabel("Next change")
            }
        }
        .controlSize(.small).padding(.horizontal, 12).frame(height: 34)
    }

    private func note(for change: TextComparison.Change, in contents: Contents) -> String? {
        if change.first.length == 0 { return "Only in item 2" }
        if change.second.length == 0 { return "Only in item 1" }
        guard !contents.comparison.grouped else { return nil }
        let first = (contents.text[0].string as NSString).substring(with: change.first)
        let second = (contents.text[1].string as NSString).substring(with: change.second)
        if first == second { return "Different Unicode forms" }
        if first.allSatisfy(\.isNewline) && second.allSatisfy(\.isNewline) { return "Different line endings" }
        if first.allSatisfy(\.isWhitespace) && second.allSatisfy(\.isWhitespace) { return "Different spacing" }
        return nil
    }

    private func move(_ backwards: Bool) {
        guard let count = contents?.comparison.changes.count, count > 1 else { return }
        index = (index + (backwards ? -1 : 1) + count) % count
    }

    private func pane(_ number: Int, text: NSAttributedString, ranges: [NSRange]) -> some View {
        let clip = clips[number]
        let current = ranges.isEmpty ? nil : ranges[index]
        let navigate: ((Bool) -> Void)? = ranges.count > 1 ? { move($0) } : nil
        let preview = TextPreview(text: text, label: "Text of item \(number + 1)", rich: false, copyText: {
            history.write([clip.id], plain: true, copyOnly: true, asText: $0) != nil
        }, ranges: ranges, current: current, move: navigate)
        return VStack(spacing: 0) {
            HStack {
                Text("\(number + 1)").fontWeight(.semibold)
                Text(clip.title.isEmpty ? clip.source.name : clip.title).lineLimit(1)
                    .help("\(clip.source.name) · \(clip.date.formatted())")
                Spacer()
                Button {
                    app.paste([clip.id], plain: true, copyOnly: true, asText: text.string)
                } label: {
                    Image(systemName: "doc.on.doc")
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Copy text of item \(number + 1)").help("Copy this item as plain text")
            }
            .font(.callout).padding(.horizontal, 12).frame(height: 30)
            .background(Color.primary.opacity(0.055))
            preview
        }
        .frame(maxWidth: .infinity)
    }
}

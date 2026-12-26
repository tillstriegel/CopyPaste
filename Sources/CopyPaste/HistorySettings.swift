import SwiftUI

extension AppController {
    func confirmCleanup(_ request: HistoryCleanup, review: CleanupReview) -> Bool {
        let title: String
        let action: String
        switch request {
        case .limits:
            title = "Apply new history limits?"
            action = "Apply Limits"
        case .clear:
            title = review.ids.isEmpty ? "Clear undo history?" : "Clear the matching items from History?"
            action = "Clear History"
        }
        var details: [String] = []
        if review.deleteCount > 0 {
            details.append(review.deleteCount == 1 ? "One item will be deleted." : "\(review.deleteCount) items will be deleted.")
        }
        if !review.pinned.isEmpty {
            details.append(review.pinned.count == 1 ? "One item will stay in its projects." :
                           "\(review.pinned.count) items will stay in their projects.")
        }
        details.append("This clears Undo and cannot be reversed. Your current clipboard will stay as it is.")
        return prompt(title, message: details.joined(separator: " "), action: action, destructive: true)
    }
}

struct SourcePicker: View {
    let library: Library
    @Binding var selection: Source?
    var historyOnly = false

    var body: some View {
        Picker("Application", selection: $selection) {
            Text("All apps").tag(Source?.none)
            let apps = sources
            let names = Dictionary(grouping: apps, by: \.name)
            ForEach(apps, id: \.self) { source in
                let duplicate = (names[source.name]?.count ?? 0) > 1
                let identifier = source.bundleID.isEmpty ? "Unknown app" : source.bundleID
                Text(duplicate ? "\(source.name) (\(identifier))" : source.name).tag(Optional(source))
            }
        }
    }

    private var sources: [Source] {
        var apps = Set(library.clips.values.lazy.filter { !historyOnly || $0.inHistory }.map(\.source))
        if let selection { apps.insert(selection) }
        return apps.sorted { ($0.name, $0.bundleID) < ($1.name, $1.bundleID) }
    }
}

struct HistorySettings: View {
    @ObservedObject var history: History
    let app: AppController
    @State private var filter = CleanupFilter()
    @State private var usage: Store.Usage?
    @State private var error: String?

    private var limits: Binding<HistoryLimits> {
        Binding(get: { history.limits }, set: { apply(.limits($0)) })
    }

    private func apply(_ request: HistoryCleanup) {
        error = nil
        var cancelled = false
        let saved = history.clean(request) { review in
            cancelled = !app.confirmCleanup(request, review: review)
            return !cancelled
        }
        if !saved && !cancelled { error = history.notice }
    }

    var body: some View {
        Form {
            Section {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        let count = history.library.clips.values.lazy.filter(\.inHistory).count
                        let pinned = Set(history.library.projects.flatMap(\.members)).count
                        Text("\(count) \(count == 1 ? "item" : "items") in History").fontWeight(.medium)
                        Text("\(pinned) saved in projects").foregroundStyle(.secondary)
                    }
                    Spacer()
                    if let usage {
                        VStack(alignment: .trailing, spacing: 3) {
                            Text("\(size(usage.fileBytes)) on disk")
                            Text("\(size(usage.reusableBytes)) reusable").foregroundStyle(.secondary)
                        }.help("The library reuses empty space for new copies after cleanup.")
                    } else { Text("Size unavailable").foregroundStyle(.secondary) }
                }
            }
            Section("Automatic cleanup") {
                Picker("Keep history for", selection: limits.days) {
                    Text("One day").tag(1)
                    Text("One week").tag(7)
                    Text("30 days").tag(30)
                    Text("90 days").tag(90)
                    Text("One year").tag(365)
                    Text("Forever").tag(0)
                }
                Picker("Maximum items", selection: limits.count) {
                    Text("No limit").tag(Int?.none)
                    ForEach([100, 500, 1000, 5000, 10000], id: \.self) { count in
                        Text(count.formatted()).tag(Optional(count))
                    }
                }
                Text("Items saved in projects stay there when they leave History.").foregroundStyle(.secondary)
            }
            Section("Clear from History") {
                Picker("Copied", selection: $filter.period) {
                    ForEach(CleanupFilter.Period.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                SourcePicker(library: history.library, selection: $filter.source, historyOnly: true)
                Picker("Type", selection: $filter.kind) {
                    Text("All types").tag(Kind?.none)
                    ForEach(Kind.allCases, id: \.self) { Text($0.rawValue).tag(Optional($0)) }
                }
                HStack {
                    let count = filter.matching(history.library, through: Date()).count
                    let canClearUndo = filter == CleanupFilter() && (history.canUndo || history.canRedo)
                    Text("\(count) \(count == 1 ? "match" : "matches")").foregroundStyle(.secondary)
                    Spacer()
                    Button(count == 0 && canClearUndo ? "Clear Undo History…" : "Clear History…") {
                        apply(.clear(filter))
                    }.disabled(count == 0 && !canClearUndo)
                }
                if let error { Text(error).foregroundStyle(.red) }
            }
        }
        .formStyle(.grouped)
        .onReceive(history.$library) { _ in usage = try? history.store.usage() }
    }

    private func size(_ bytes: Int64) -> String {
        bytes == 0 ? "0 bytes" : ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

import SwiftUI

extension AppController {
    func reclaimSpace(_ usage: Store.Usage) async throws -> (usage: Store.Usage, returned: Int64)? {
        guard !dialogOpen, !history.sessionInactive, let preferences, preferences.isVisible else { return nil }
        dialogOpen = true
        defer { dialogOpen = false }
        var message = "Your items, projects and Undo history will stay intact. Clipboard capture will pause until this finishes."
        if !usage.incremental {
            let size = ByteCountFormatter.string(fromByteCount: usage.fileBytes * 2, countStyle: .file)
            message += " The first cleanup may need up to \(size) of temporary space."
        }
        let alert = NSAlert()
        alert.messageText = "Return unused space to macOS?"
        alert.informativeText = message
        alert.addButton(withTitle: "Reclaim Space")
        alert.addButton(withTitle: "Cancel")
        let presentation = history.presentation
        pendingDecision = alert.window
        let response = await alert.beginSheetModal(for: preferences)
        pendingDecision = nil
        guard response == .alertFirstButtonReturn, history.presentation == presentation else { return nil }
        // The confirmation may have stayed open across several clipboard changes.
        let start = try history.store.usage()
        let after = try await history.reclaimSpace()
        return (after, max(0, start.fileBytes - after.fileBytes))
    }

    func confirmCleanup(_ request: HistoryCleanup, review: CleanupReview) -> Bool {
        let title: String
        let action: String
        switch request {
        case .limits:
            title = "Apply new history limits?"
            action = "Apply Limits"
        case .clear:
            title = review.ids.isEmpty ? "Clear remaining history?" : "Clear the matching items from History?"
            action = "Clear History"
        }
        var details: [String] = []
        if review.deleteCount > 0 {
            let count = review.deleteCount == 1 ? "One item" : "\(review.deleteCount) items"
            let stored = review.deletedBytes.map { " (\(ByteCountFormatter.string(fromByteCount: $0, countStyle: .file)))" }
            details.append("\(count)\(stored ?? "") will be deleted.")
        }
        if !review.pinned.isEmpty {
            details.append(review.pinned.count == 1 ? "One item will stay in its projects." :
                           "\(review.pinned.count) items will stay in their projects.")
        }
        if request.discardsDraft(history.heldDraft, review: review) {
            details.append("Your unfinished draft will be discarded.")
        }
        details.append("This clears Undo and cannot be reversed. Your current clipboard will stay as it is.")
        return prompt(title, message: details.joined(separator: " "), action: action, destructive: true)
    }
}

struct HistorySettings: View {
    @ObservedObject var history: History
    let app: AppController
    @State private var filter = CleanupFilter()
    @State private var sizes: [UUID: Int64]?
    @State private var usage: Store.Usage?
    @State private var storageStatus: String?
    @State private var storageError: String?
    @State private var error: String?

    private var limits: Binding<HistoryLimits> {
        Binding(get: { history.limits }, set: { apply(.limits($0)) })
    }

    private func refreshSizes() {
        sizes = try? filter.minimumSize.map { try history.store.itemSizes(atLeast: $0) }
    }

    private func apply(_ request: HistoryCleanup) {
        error = nil
        storageStatus = nil
        storageError = nil
        var cancelled = false
        let saved = history.clean(request) { review in
            cancelled = !app.confirmCleanup(request, review: review)
            return !cancelled
        }
        if !saved && !cancelled { error = history.notice }
    }

    private func reclaim(_ before: Store.Usage) async {
        storageStatus = nil
        storageError = nil
        do {
            guard let result = try await app.reclaimSpace(before) else { return }
            usage = result.usage
            storageStatus = result.returned == 0 ? "No space returned" : "Returned \(size(result.returned))"
        } catch is CancellationError {
            usage = try? history.store.usage()
            storageStatus = "Canceled"
        } catch {
            storageError = error.localizedDescription
        }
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
                            Text(storageStatus ?? "\(size(usage.reusableBytes)) reusable").foregroundStyle(.secondary)
                        }.help("The library reuses empty space for new copies after cleanup.")
                        if usage.reusableBytes > 0 {
                            Button("Reclaim Space…") { Task { await reclaim(usage) } }
                                .controlSize(.small)
                        }
                    } else { Text("Size unavailable").foregroundStyle(.secondary) }
                }
                if let storageError { Text(storageError).foregroundStyle(.red) }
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
                Picker("Unpinned storage target", selection: limits.unpinnedBytes) {
                    Text("No limit").tag(Int64?.none)
                    ForEach([250, 500, 1000, 2000, 5000, 10000], id: \.self) { megabytes in
                        let bytes = Int64(megabytes) * 1_000_000
                        Text(size(bytes)).tag(Optional(bytes))
                    }
                }
                .help("Keep the most recently used items. The newest unpinned item stays even if it exceeds the target.")
            } header: {
                Text("Automatic cleanup")
            } footer: {
                Text("Pinned items stay in projects and don’t count toward the storage target.")
            }
            Section("Clear from History") {
                Picker("Copied", selection: $filter.period) {
                    ForEach(CleanupFilter.Period.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                Picker("Application", selection: $filter.source) {
                    Text("All apps").tag(Source?.none)
                    let apps = history.library.sourceOptions(including: filter.source, historyOnly: true)
                    ForEach(apps, id: \.source) { app in Text(app.title).tag(Optional(app.source)) }
                }
                Picker("Type", selection: $filter.kind) {
                    Text("All types").tag(Kind?.none)
                    ForEach(Kind.allCases, id: \.self) { Text($0.rawValue).tag(Optional($0)) }
                }
                Picker("Stored size", selection: $filter.minimumSize) {
                    Text("All sizes").tag(CleanupFilter.Size?.none)
                    ForEach(CleanupFilter.Size.allCases, id: \.self) { minimum in
                        Text("At least \(size(minimum.rawValue))").tag(Optional(minimum))
                    }
                }
                .help("Includes all copied formats, saved text and labels.")
                .onChange(of: filter.minimumSize) { refreshSizes() }
                HStack {
                    let ids = filter.matching(history.library, through: Date(), sizes: sizes)
                    let count = ids.count
                    let canClearMore = filter == CleanupFilter() && (history.canUndo || history.canRedo || history.heldDraft != nil)
                    if filter.minimumSize != nil && sizes == nil {
                        Text("Sizes unavailable").foregroundStyle(.red)
                        Button("Retry") { refreshSizes() }.controlSize(.small)
                    } else {
                        let matches = count == 1 ? "1 match" : "\(count) matches"
                        let total = sizes.map { bytes in ids.reduce(0) { $0 + (bytes[$1] ?? 0) } }
                        Text(matches + (total.map { " · \(size($0))" } ?? "")).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(count == 0 && canClearMore && history.heldDraft == nil ? "Clear Undo History…" : "Clear History…") {
                        apply(.clear(filter))
                    }.disabled(count == 0 && !canClearMore)
                }
                if let error { Text(error).foregroundStyle(.red) }
            }
        }
        .formStyle(.grouped)
        .onReceive(history.$library) { _ in
            guard history.spaceRecovery == nil else { return }
            storageStatus = nil
            usage = try? history.store.usage()
            refreshSizes()
        }
    }

    private func size(_ bytes: Int64) -> String {
        bytes == 0 ? "0 bytes" : ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

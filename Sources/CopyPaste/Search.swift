import Foundation
import os

struct SearchQuery {
    let terms: [String]

    init(_ query: String) {
        var terms: [String] = []
        var rest = query[...]
        while let start = rest.firstIndex(where: { !$0.isWhitespace }) {
            rest = rest[start...]
            if rest.first == "\"", let end = rest.dropFirst().firstIndex(of: "\"") {
                let phrase = rest[rest.index(after: start)..<end]
                if !phrase.isEmpty { terms.append(String(phrase)) }
                rest = rest[rest.index(after: end)...]
            } else {
                let end = rest.firstIndex(where: \.isWhitespace) ?? rest.endIndex
                terms.append(String(rest[..<end]))
                rest = rest[end...]
            }
        }
        self.terms = terms
    }

    func matchRanges(in text: String) -> [Range<String.Index>] {
        // A diacritic-insensitive search can stop between a letter and its accent.
        terms.compactMap { text.localizedStandardRange(of: $0) }.map { text.rangeOfComposedCharacterSequences(for: $0) }
    }

    func firstMatch(in text: String) -> Range<String.Index>? {
        matchRanges(in: text).min { $0.lowerBound < $1.lowerBound }
    }

    // Keep the first match visible even when it is far beyond the start of the clip.
    func excerpt(in text: String, limit: Int = 160, context: Int = 24) -> String {
        let match = firstMatch(in: text)?.lowerBound ?? text.startIndex
        var start = text.index(match, offsetBy: -min(context, limit / 3), limitedBy: text.startIndex) ?? text.startIndex
        if start > text.startIndex, let space = text[start..<match].firstIndex(where: \.isWhitespace) {
            start = text.index(after: space)
        }
        let end = text.index(start, offsetBy: limit, limitedBy: text.endIndex) ?? text.endIndex
        return (start == text.startIndex ? "" : "…") + text[start..<end] + (end == text.endIndex ? "" : "…")
    }
}

// One search at a time bounds work while the user is still typing.
actor LibrarySearch {
    func results(in library: Library, ordered: [Clip], project: UUID?, filter: Filter) async -> [Clip] {
        guard !Task.isCancelled else { return [] }
        // Dispatch workers do not inherit the Swift task's cancellation state.
        let cancelled = OSAllocatedUnfairLock(initialState: false)
        return await withTaskCancellationHandler {
            library.results(project: project, filter: filter, ordered: ordered,
                            isCancelled: { cancelled.withLock { $0 } })
        } onCancel: {
            cancelled.withLock { $0 = true }
        }
    }
}

// Many clips share the same app and kind. Search these fields once per query.
struct ClipMatcher {
    private struct Category: Hashable {
        let kind: Kind
        let app: String
    }

    let filter: Filter
    let search: SearchQuery
    private let earliestCopy: Date?
    private let locale = Locale.current as NSLocale
    private var contentTerms: [Category: [String]] = [:]

    init(filter: Filter, now: Date) {
        self.filter = filter
        self.search = filter.search
        earliestCopy = filter.rollingCutoff(at: now)
    }

    // A few long documents can cost more to search than thousands of short notes.
    static func isLarge(_ clips: [Clip]) -> Bool {
        if clips.count >= 4_000 { return true }
        var bytes = 0
        for clip in clips {
            bytes += clip.title.utf8.count + clip.text.utf8.count + clip.recognizedText.utf8.count
            if bytes >= 2 * 1024 * 1024 { return true }
        }
        return false
    }

    func results(in clips: [Clip], isCancelled: @Sendable () -> Bool = { false },
                 eligible: @Sendable (Clip) -> Bool = { _ in true }) -> [Clip] {
        // Keep small or metadata-only searches on one thread. For a large search, each
        // part gets its own category cache. Merge in shelf order before accepting a paste.
        let parallel = !search.terms.isEmpty && Self.isLarge(clips)
        let parts = parallel ? min(4, clips.count) : 1
        @Sendable func scan(_ range: Range<Int>) -> [Clip] {
            var matcher = self
            var found: [Clip] = []
            for index in range {
                if index.isMultiple(of: 8) && isCancelled() { return [] }
                let clip = clips[index]
                if eligible(clip) && matcher.matches(clip) { found.append(clip) }
            }
            return found
        }
        guard parts > 1 else { return scan(clips.indices) }
        let matches = OSAllocatedUnfairLock(initialState: [[Clip]](repeating: [], count: parts))
        DispatchQueue.concurrentPerform(iterations: parts) { part in
            let range = (clips.count * part / parts)..<(clips.count * (part + 1) / parts)
            let found = scan(range)
            matches.withLock { $0[part] = found }
        }
        guard !isCancelled() else { return [] }
        return matches.withLock { $0.flatMap { $0 } }
    }

    mutating func matches(_ clip: Clip) -> Bool {
        if let kind = filter.kind, clip.kind != kind { return false }
        if let source = filter.source, clip.source != source { return false }
        if let earliestCopy, clip.date < earliestCopy { return false }
        if case .dates(let range) = filter.period, !range.contains(clip.date) { return false }
        if search.terms.isEmpty { return true }

        let category = Category(kind: clip.kind, app: clip.source.name)
        if contentTerms[category] == nil {
            contentTerms[category] = search.terms.filter {
                !category.app.localizedStandardContains($0) && !category.kind.rawValue.localizedStandardContains($0)
            }
        }
        return (contentTerms[category] ?? []).allSatisfy { term in
            contains(clip.title, term) || contains(clip.text, term) || contains(clip.recognizedText, term)
        }
    }

    // Use the same locale and comparison rules as localizedStandardContains, without
    // looking up the current locale for every field in a large history.
    private func contains(_ value: String, _ term: String) -> Bool {
        guard !value.isEmpty else { return false }
        let source = value as CFString
        return CFStringFindWithOptionsAndLocale(source, term as CFString, CFRangeMake(0, CFStringGetLength(source)),
            [.compareCaseInsensitive, .compareDiacriticInsensitive, .compareNonliteral], locale, nil)
    }
}

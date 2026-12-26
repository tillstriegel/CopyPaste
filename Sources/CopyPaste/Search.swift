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

// Many clips share the same app and kind. Search these fields once per query.
struct ClipMatcher {
    private struct Category: Hashable {
        let kind: Kind
        let app: String
    }

    let filter: Filter
    let search: SearchQuery
    let now: Date
    private let locale = Locale.current as NSLocale
    private var contentTerms: [Category: [String]] = [:]

    init(filter: Filter, now: Date) {
        self.filter = filter
        self.search = filter.search
        self.now = now
    }

    func results(in clips: [Clip], eligible: @Sendable (Clip) -> Bool = { _ in true }) -> [Clip] {
        // Keep small or metadata-only searches on one thread. For a large search, each
        // part gets its own category cache. Merge in shelf order before accepting a paste.
        let parts = min(4, clips.count / 1_000)
        guard !search.terms.isEmpty, parts > 1 else {
            var matcher = self
            return clips.filter { eligible($0) && matcher.matches($0) }
        }
        let matches = OSAllocatedUnfairLock(initialState: [[Clip]](repeating: [], count: parts))
        DispatchQueue.concurrentPerform(iterations: parts) { part in
            let range = (clips.count * part / parts)..<(clips.count * (part + 1) / parts)
            var matcher = self
            let found = clips[range].filter { eligible($0) && matcher.matches($0) }
            matches.withLock { $0[part] = found }
        }
        return matches.withLock { $0.flatMap { $0 } }
    }

    mutating func matches(_ clip: Clip) -> Bool {
        if let kind = filter.kind, clip.kind != kind { return false }
        if let source = filter.source, clip.source.name != source { return false }
        if let days = filter.days, now.timeIntervalSince(clip.date) > Double(days) * 86400 { return false }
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

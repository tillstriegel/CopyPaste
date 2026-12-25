import Foundation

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
    private var contentTerms: [Category: [String]] = [:]

    init(filter: Filter, now: Date) {
        self.filter = filter
        self.search = filter.search
        self.now = now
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
            (!clip.title.isEmpty && clip.title.localizedStandardContains(term))
                || (!clip.text.isEmpty && clip.text.localizedStandardContains(term))
                || (!clip.recognizedText.isEmpty && clip.recognizedText.localizedStandardContains(term))
        }
    }
}

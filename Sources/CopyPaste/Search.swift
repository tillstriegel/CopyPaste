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

    func matches(_ clip: Clip) -> Bool {
        terms.allSatisfy { term in
            clip.title.localizedStandardContains(term) || clip.kind.rawValue.localizedStandardContains(term)
                || clip.source.name.localizedStandardContains(term) || clip.text.localizedStandardContains(term)
                || clip.recognizedText.localizedStandardContains(term)
        }
    }

    func matchRanges(in text: String) -> [Range<String.Index>] {
        // A diacritic-insensitive search can stop between a letter and its accent.
        terms.compactMap { text.localizedStandardRange(of: $0) }.map { text.rangeOfComposedCharacterSequences(for: $0) }
    }

    func firstMatch(in text: String) -> Range<String.Index>? {
        matchRanges(in: text).min { $0.lowerBound < $1.lowerBound }
    }

    // Keep the first match visible even when it is far beyond the start of the clip.
    func excerpt(in text: String, limit: Int = 160) -> String {
        let match = firstMatch(in: text)?.lowerBound ?? text.startIndex
        let start = text.index(match, offsetBy: -min(24, limit / 3), limitedBy: text.startIndex) ?? text.startIndex
        let end = text.index(start, offsetBy: limit, limitedBy: text.endIndex) ?? text.endIndex
        return (start == text.startIndex ? "" : "…") + text[start..<end] + (end == text.endIndex ? "" : "…")
    }
}

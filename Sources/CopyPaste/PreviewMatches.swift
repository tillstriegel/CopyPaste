import Foundation

// Keep AppKit's UTF-16 ranges, including the full composed character for an accent match.
struct PreviewMatches {
    private static let limit = 200
    private let text: NSString
    private let terms: Set<String>
    private(set) var ranges: [NSRange] = []
    private(set) var current: NSRange?
    private(set) var hasMore = false

    var canNavigate: Bool { hasMore || ranges.count > 1 }
    var position: String {
        if hasMore { return "\(Self.limit)+ matches" }
        guard let current, let index = ranges.firstIndex(of: current) else { return "" }
        return "\(index + 1) of \(ranges.count)"
    }

    init(_ search: SearchQuery = SearchQuery(""), in string: String = "") {
        text = string as NSString
        terms = Set(search.terms)
        var found = Set<NSRange>()
        for term in terms {
            var start = 0
            while start < text.length {
                let rest = NSRange(location: start, length: text.length - start)
                guard let match = find(term, in: rest, backwards: false) else { break }
                found.insert(match)
                // A common word can occur hundreds of thousands of times. Find each hit on demand.
                if found.count > Self.limit {
                    hasMore = true
                    current = nearest(in: NSRange(location: 0, length: text.length), backwards: false)
                    return
                }
                start = NSMaxRange(match)
            }
        }
        for match in found.sorted(by: { $0.location < $1.location }) {
            if let last = ranges.last, NSMaxRange(last) > match.location {
                ranges[ranges.count - 1] = NSUnionRange(last, match)
            } else {
                ranges.append(match)
            }
        }
        current = ranges.first
    }

    mutating func move(backwards: Bool) {
        guard let current, canNavigate else { return }
        if let index = ranges.firstIndex(of: current) {
            let step = backwards ? -1 : 1
            self.current = ranges[(index + step + ranges.count) % ranges.count]
        } else {
            let rest = backwards ? NSRange(location: 0, length: current.location) :
                NSRange(location: NSMaxRange(current), length: text.length - NSMaxRange(current))
            self.current = nearest(in: rest, backwards: backwards) ??
                nearest(in: NSRange(location: 0, length: text.length), backwards: backwards)
        }
    }

    private func nearest(in range: NSRange, backwards: Bool) -> NSRange? {
        terms.compactMap { find($0, in: range, backwards: backwards) }.min {
            if $0.location == $1.location { return $0.length > $1.length }
            return backwards ? $0.location > $1.location : $0.location < $1.location
        }
    }

    private func find(_ term: String, in range: NSRange, backwards: Bool) -> NSRange? {
        guard range.length > 0 else { return nil }
        var options: NSString.CompareOptions = [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]
        if backwards { options.insert(.backwards) }
        let hit = text.range(of: term, options: options, range: range, locale: .current)
        guard hit.location != NSNotFound, hit.length > 0 else { return nil }
        return text.rangeOfComposedCharacterSequences(for: hit)
    }
}

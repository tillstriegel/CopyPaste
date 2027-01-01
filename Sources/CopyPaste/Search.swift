import Foundation
import os

struct SearchQuery {
    private(set) var terms: [String] = []
    private(set) var apps: [String] = []
    private(set) var kinds: Set<Kind> = []
    private(set) var projects: [String] = []
    private(set) var pinnedOnly = false
    private(set) var templatesOnly = false

    var usesProjects: Bool { pinnedOnly || !projects.isEmpty }
    var isEmpty: Bool { terms.isEmpty && apps.isEmpty && kinds.isEmpty && !usesProjects && !templatesOnly }

    init(_ query: String, allowFilters: Bool = false) {
        var rest = query[...]
        while let start = rest.firstIndex(where: { !$0.isWhitespace }) {
            rest = rest[start...]
            // A quoted term is always literal, even if it looks like a filter.
            if allowFilters, rest.first != "\"",
               let colon = rest.firstIndex(where: { $0 == ":" || $0.isWhitespace }), rest[colon] == ":" {
                let (value, remaining) = Self.readTerm(rest[rest.index(after: colon)...])
                if addFilter(rest[..<colon], value: value) {
                    rest = remaining
                    continue
                }
            }
            let (term, remaining) = Self.readTerm(rest)
            if !term.isEmpty { terms.append(String(term)) }
            rest = remaining
        }
    }

    private static func readTerm(_ input: Substring) -> (Substring, Substring) {
        if input.first == "\"", let end = input.dropFirst().firstIndex(of: "\"") {
            return (input.dropFirst()[..<end], input[input.index(after: end)...])
        }
        let end = input.firstIndex(where: \.isWhitespace) ?? input.endIndex
        return (input[..<end], input[end...])
    }

    private mutating func addFilter(_ name: Substring, value: Substring) -> Bool {
        guard !value.isEmpty, !value.hasPrefix("//"), value.first != "\"" else { return false }
        switch name.lowercased() {
        case "app": apps.append(String(value))
        case "project": projects.append(String(value))
        case "type":
            let type = value.lowercased() == "rich" ? "rich text" : value.lowercased()
            guard let kind = Kind.allCases.first(where: { $0.rawValue.lowercased() == type }) else { return false }
            kinds.insert(kind)
        case "is" where value.lowercased() == "pinned": pinnedOnly = true
        case "is" where value.lowercased() == "template": templatesOnly = true
        default: return false
        }
        return true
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
    private enum CategoryMatch {
        case excluded
        case search([String])
    }
    private var categories: [Category: CategoryMatch] = [:]
    private var templatesOnly: Bool { filter.templatesOnly || search.templatesOnly }

    init(filter: Filter, now: Date) {
        self.filter = filter
        self.search = filter.search
        earliestCopy = filter.rollingCutoff(at: now)
    }

    // Project files have no source app or pin metadata.
    init(text: String) {
        filter = Filter()
        search = SearchQuery(text)
        earliestCopy = nil
    }

    // A few long documents can cost more to search than thousands of short notes.
    static func isLarge(_ clips: some Collection<Clip>) -> Bool {
        if clips.count >= 4_000 { return true }
        var bytes = 0
        for clip in clips {
            bytes += clip.title.utf8.count + clip.text.utf8.count + clip.recognizedText.utf8.count
            if bytes >= 2 * 1024 * 1024 { return true }
        }
        return false
    }

    func results(in clips: [Clip], limit: Int = .max, isCancelled: @Sendable () -> Bool = { false },
                 eligible: @Sendable (Clip) -> Bool = { _ in true }) -> [Clip] {
        guard limit > 0 else { return [] }
        // Keep small or metadata-only searches on one thread. For a large search, each
        // part gets its own category cache. Merge in shelf order before accepting a paste.
        let parallel = (!search.terms.isEmpty || templatesOnly) && Self.isLarge(clips)
        let parts = parallel ? min(4, clips.count) : 1
        @Sendable func scan(_ range: Range<Int>) -> [Clip] {
            var matcher = self
            var found: [Clip] = []
            for index in range {
                if index.isMultiple(of: 8) && isCancelled() { return [] }
                let clip = clips[index]
                if eligible(clip) && matcher.matches(clip) {
                    found.append(clip)
                    if found.count == limit { break }
                }
            }
            return found
        }
        guard parts > 1 else { return scan(clips.indices) }
        // Check recent copies first for Return and numbered paste. A miss still
        // searches the rest in parallel, without scanning these clips twice.
        let start = limit != .max && !Self.isLarge(clips.prefix(64)) ? min(64, clips.count) : 0
        let recent = scan(0..<start)
        if recent.count == limit || start == clips.count { return recent }
        let remaining = clips.count - start
        let matches = OSAllocatedUnfairLock(initialState: [[Clip]](repeating: [], count: parts))
        DispatchQueue.concurrentPerform(iterations: parts) { part in
            let range = (start + remaining * part / parts)..<(start + remaining * (part + 1) / parts)
            let found = scan(range)
            matches.withLock { $0[part] = found }
        }
        guard !isCancelled() else { return [] }
        let rest = matches.withLock { $0.flatMap { $0 } }
        if limit == .max { return rest }
        return recent + rest.prefix(limit - recent.count)
    }

    mutating func matches(_ clip: Clip) -> Bool {
        if let kind = filter.kind, clip.kind != kind { return false }
        if let source = filter.source, clip.source != source { return false }
        if let earliestCopy, clip.date < earliestCopy { return false }
        if case .dates(let range) = filter.period, !range.contains(clip.date) { return false }
        if !search.kinds.isEmpty && !search.kinds.contains(clip.kind) { return false }
        if templatesOnly {
            guard clip.canPasteText, clip.hasTextMarker("{{"), DraftFields.containsField(in: clip.text) else { return false }
        }
        if search.terms.isEmpty && search.apps.isEmpty { return true }

        let category = Category(kind: clip.kind, app: clip.source.name)
        if categories[category] == nil {
            if !search.apps.isEmpty && !search.apps.contains(where: category.app.localizedStandardContains) {
                categories[category] = .excluded
                return false
            }
            categories[category] = .search(search.terms.filter {
                !category.app.localizedStandardContains($0) && !category.kind.rawValue.localizedStandardContains($0)
            })
        }
        guard case .search(let terms) = categories[category] else { return false }
        return terms.allSatisfy { term in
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

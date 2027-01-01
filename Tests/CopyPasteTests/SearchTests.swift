import Combine
import Testing
import Foundation
import os
@testable import CopyPaste

@MainActor func waitForSearch(_ history: History) async throws {
    // Other tests can occupy the main actor while a search finishes.
    // Wait for the shelf to publish its results, with a timeout for a stalled search.
    let updates = history.$results.timeout(.seconds(30), scheduler: DispatchQueue.main)
    for await _ in updates.values {
        if !history.isSearching { return }
    }
    try #require(!history.isSearching)
}

@Test func cancellingALargeSearchStopsWorkAndDiscardsPartialResults() {
    let items = Array(repeating: Capture.text("Match").clip, count: 8_000)
    let inspected = OSAllocatedUnfairLock(initialState: 0)
    let matcher = ClipMatcher(filter: Filter(query: "match"), now: Date())
    let results = matcher.results(in: items, isCancelled: { inspected.withLock { $0 >= 100 } }) { _ in
        inspected.withLock { $0 += 1 }
        return true
    }
    let count = inspected.withLock { $0 }
    #expect(count >= 100 && count < items.count)
    #expect(results.isEmpty)
    #expect(matcher.results(in: items).count == items.count)
}

@MainActor @Test func typingNeverLetsAnEarlierSearchReplaceTheLatestResults() async throws {
    try await withAsyncHistory { history in
        let large = String(repeating: "Notes from the studio. ", count: 100_000)
        let first = try #require(history.add(.text(large + "Selected passage")))
        let second = try #require(history.add(.text("Newer text")))
        let version = history.board.changeCount
        history.filter.query = "newer"
        #expect(history.isSearching && history.results.isEmpty && history.selected.isEmpty)
        await Task.yield()
        history.filter.query = "absent"
        history.filter.query = "studio \"selected passage\""
        try await waitForSearch(history)
        #expect(history.results.map(\.id) == [first] && history.selected == [first])

        history.filter.query = "Newer"
        history.finishSearch()
        #expect(!history.isSearching && history.selected == [second])
        history.filter.query = "absent"
        history.filter = Filter()
        #expect(!history.isSearching && history.results.map(\.id) == [second, first])
        #expect(history.board.changeCount == version)
    }
}

@MainActor @Test func changingFiltersDuringALargeSearchKeepsOnlyTheLatestSelection() async throws {
    try await withAsyncHistory { history in
        let large = String(repeating: "Studio programme ", count: 132_000)
        let first = try #require(history.add(.text(large + "violet")))
        let second = try #require(history.add(.text("Violet invitation")))
        let project = Project(name: "Book", color: 2, members: [first])
        history.change { $0.projects = [project] }
        history.filter.query = "violet"
        history.filter.pinnedOnly = true
        #expect(history.isSearching && history.results.isEmpty && history.selected.isEmpty)
        try await waitForSearch(history)
        #expect(history.selected == [first])

        history.filter.kind = .link
        history.filter = Filter(query: "violet", kind: .text)
        #expect(history.isSearching && history.selected.isEmpty)
        history.finishSearch()
        #expect(history.results.map(\.id) == [second, first] && history.selected == [second])
        history.filter.pinnedOnly = true
        history.change { try $0.addToProject([second], to: project.id) }
        try await waitForSearch(history)
        #expect(history.results.map(\.id) == [second, first])
    }
}

@MainActor @Test func aNewCopyAndAnOpenProjectSupersedePendingSearches() async throws {
    try await withAsyncHistory { history in
        let original = try #require(history.add(.text(String(repeating: "Text ", count: 450_000))))
        let project = Project(name: "Book", color: 2, members: [original])
        history.change { $0.projects = [project] }
        history.filter.query = "cover"
        let latest = try #require(history.add(.text("New cover")))
        try await waitForSearch(history)
        #expect(history.results.map(\.id) == [latest])
        history.filter.query = "cover design"
        history.show(project.id)
        #expect(!history.isSearching && history.selected == [original])
        history.filter.query = "text"
        try await waitForSearch(history)
        #expect(history.project == project.id && history.results.map(\.id) == [original])
        history.filter.query = "text design"
        history.change { $0.delete([original]) }
        try await waitForSearch(history)
        #expect(history.results.isEmpty && history.cursor == nil && !history.canUsePasteSpecial)
    }
}

@MainActor @Test func pendingSearchMergesCapturesReplacementsDeletionsAndPasteOrder() async throws {
    try await withAsyncHistory { history in
        let large = String(repeating: "Studio programme ", count: 132_000)
        let first = try #require(history.add(.text(large + "violet")))
        let second = try #require(history.add(.text("Violet invitation")))
        let deleted = try #require(history.add(.text("Violet sketch")))
        let changed = try #require(history.add(.text("Print run")))
        history.filter.query = "violet"
        let latest = try #require(history.add(.text("New violet proof")))
        history.change { $0.delete([deleted]) }
        try #require(history.replace(second, with: .text("Invitation")))
        try #require(history.replace(changed, with: .text("Violet revision")))
        history.markPasted([changed, first])
        #expect(history.isSearching && history.results.isEmpty && history.selected.isEmpty)
        try await waitForSearch(history)
        #expect(history.results.map(\.id) == [changed, first, latest])
        #expect(history.results.first?.text == "Violet revision" && history.selected == [changed])

        history.filter.query = "invitation"
        history.change { $0.clips[latest]?.title = "Invitation" }
        history.filter.query = "revision"
        try await waitForSearch(history)
        #expect(history.results.map(\.id) == [changed])
    }
}

@MainActor @Test func rollingTimeFilterUsesTheCopyDateAndKeepsTheLibraryIntact() throws {
    try withHistory { history, board in
        let now = Date()
        let recent = try #require(history.add(.text("Gallery notes")))
        let older = try #require(history.add(.text("Gallery tickets")))
        history.change { $0.clips[older]?.date = now.addingTimeInterval(-86_390) }
        history.markPasted([older])
        let library = history.library
        let version = board.changeCount
        history.filter = Filter(query: "gallery", period: .recent(1))
        history.refreshTimeFilter(at: now.addingTimeInterval(10))
        #expect(history.results.map(\.id) == [older, recent])
        history.refreshTimeFilter(at: now.addingTimeInterval(11))
        #expect(history.results.map(\.id) == [recent] && history.selected == [recent])
        history.refreshTimeFilter(at: now.addingTimeInterval(86_500))
        #expect(history.results.isEmpty && history.selected.isEmpty && !history.canUsePasteSpecial)
        #expect(history.library == library && board.changeCount == version)
    }
}

@Test func filteringByAppKeepsDistinctAppsWithTheSameNameSeparate() {
    let writing = Source(name: "Editor", bundleID: "test.text")
    let drawing = Source(name: "Editor", bundleID: "test.drawing")
    var note = sample("Monday")
    var sketch = sample("Tuesday")
    note.source = writing
    sketch.source = drawing
    var library = Library()
    let first = library.record(note)
    let second = library.record(sketch)
    let project = Project(name: "Week", color: 2, members: [first, second])
    library.projects = [project]
    let filter = Filter(source: writing)
    #expect(library.results(project: nil, filter: filter).map(\.id) == [first])
    #expect(library.results(project: project.id, filter: filter).map(\.id) == [first])
    #expect(library.results(project: project.id, filter: Filter(query: "editor")).map(\.id) == [first, second])
}

@Test func findAllPreviewMatchesInReadingOrder() {
    let text = "🎟 Café,  Café noir,  cafe\u{301} and cake." as NSString
    var matches = PreviewMatches(SearchQuery("cake cafe \"café noir\" cafe"), in: text as String)
    #expect(matches.ranges.map(text.substring(with:)) == ["Café", "Café noir", "cafe\u{301}", "cake"])
    #expect(matches.position == "1 of 4")
    matches.move(backwards: true)
    #expect(matches.position == "4 of 4")
    matches.move(backwards: false)
    #expect(matches.current == matches.ranges.first)
    #expect(!PreviewMatches(SearchQuery("absent"), in: text as String).canNavigate)
}

@Test func navigateBeyondThePreviewHighlightLimit() {
    let text = "Start " + String(repeating: "word ", count: 300) + "finish"
    var matches = PreviewMatches(SearchQuery("word finish start"), in: text)
    #expect(matches.hasMore && matches.canNavigate)
    #expect(matches.current?.location == 0)
    matches.move(backwards: true)
    #expect(matches.current == (text as NSString).range(of: "finish"))
    matches.move(backwards: false)
    #expect(matches.current?.location == 0)
    for _ in 0..<301 { matches.move(backwards: false) }
    #expect(matches.current == (text as NSString).range(of: "finish"))
}

@Test func phraseSearchAcrossFields() {
    var library = Library()
    let a = library.record(sample("Send the proofs to the printer"))
    let b = library.record(sample("Send proofs and the invoice to the printer"))
    library.clips[a]?.title = "Café"
    library.clips[b]?.title = "Café"
    let filter = Filter(query: "cafe \"the proofs\" CopyPaste")
    #expect(library.results(project: nil, filter: filter).map(\.id) == [a])
    #expect(library.results(project: nil, filter: Filter(query: "the proofs")).count == 2)
    #expect(SearchQuery("  alpha   \"two words\"   beta ").terms == ["alpha", "two words", "beta"])
    #expect(SearchQuery("a\"b").terms == ["a\"b"])
}

@Test func snippetsIncludeDistantMatchesAndKeepUnicodeIntact() {
    let text = String(repeating: "🌳 ", count: 800) + "Cafe\u{301} on Friday\n" + String(repeating: "🌳", count: 800)
    let search = SearchQuery("friday cafe")
    let excerpt = search.excerpt(in: text, limit: 50)
    #expect(excerpt.hasPrefix("…"))
    #expect(excerpt.hasSuffix("…"))
    #expect(excerpt.contains("Café on Friday"))
    #expect(excerpt.count <= 52)
    #expect(search.firstMatch(in: text).map { String(text[$0]) } == "Café")
    #expect(SearchQuery("").excerpt(in: "123456", limit: 4) == "1234…")
    #expect(SearchQuery("friday").excerpt(in: "Saturday") == "Saturday")
}

@Test func pinnedSearchIncludesProjectOnlyItemsWithoutChangingPinOrder() {
    var library = Library()
    let first = library.record(sample("Poster", age: 20))
    let second = library.record(sample("Ticket", age: 10))
    let project = Project(name: "Gallery", color: 2, members: [first, second])
    library.projects = [project]
    library.expire(before: .distantFuture)
    library.record(sample("Not pinned"))
    library.clips[first]?.recognizedText = "Art Fair"
    #expect(library.results(project: nil, filter: Filter(pinnedOnly: true)).map(\.id) == [second, first])
    #expect(library.results(project: project.id, filter: Filter(pinnedOnly: true)).map(\.id) == [first, second])
    #expect(library.results(project: nil, filter: Filter(query: "\"Art Fair\"", pinnedOnly: true)).map(\.id) == [first])
    #expect(library.results(project: nil, filter: Filter(query: "   ")).map(\.text) == ["Not pinned"])
}

@Test func searchSharesOnlyAppAndKindMatches() {
    var library = Library()
    let a = library.record(sample("Garden", age: 1))
    let b = library.record(sample("Balcony", age: 2))
    let c = library.record(sample("Greenhouse", age: 3))
    let d = library.record(sample("Studio", age: 4))
    let e = library.record(sample("Plan", age: 5))
    for id in [a, b, d, e] { library.clips[id]?.source.name = "Notes" }
    library.clips[b]?.title = "Garden"
    library.clips[c]?.recognizedText = "Garden"
    library.clips[d]?.kind = .image
    library.clips[d]?.recognizedText = "Garden"
    let filter = Filter(query: "notes text garden")
    #expect(library.results(project: nil, filter: filter).map(\.id) == [a, b])
    let images = Filter(query: "notes image garden")
    #expect(library.results(project: nil, filter: images).map(\.id) == [d])
}

@Test func searchAndPreviewRespectLocalizedMatches() {
    let terms = ["cafe", "a", "が", "가", "أ", "ss", "👨", "i", "ﬁ", "Ｅ"]
    let content = ["café", "cafe\u{301}", "A", "Ａ", "かö👋🏻", "ᄀ", "ا", "Straße",
                   "👨‍👨‍👧‍👦", "👨", "i\u{307}", "ﬀ", "e", "Ö"]
    for term in terms {
        var matcher = ClipMatcher(filter: Filter(query: term), now: Date())
        for value in content {
            var clip = sample(value)
            clip.source.name = ""
            let expected = value.localizedStandardContains(term)
            #expect(matcher.matches(clip) == (expected || clip.kind.rawValue.localizedStandardContains(term)))
            #expect((PreviewMatches(matcher.search, in: value).current != nil) == expected)
        }
    }
}

@Test func searchLargeLibraryPreservesOrderProjectScopeAndFilters() {
    let now = Date()
    var library = Library()
    var project = Project(name: "Saved", color: 2)
    var ordered: [Clip] = []
    let template = sample("Meeting notes")
    for index in 0..<8_003 {
        var clip = template
        clip.id = UUID()
        clip.date = now.addingTimeInterval(-Double(index * 20))
        clip.inHistory = index.isMultiple(of: 3)
        clip.source = index.isMultiple(of: 4) ? Source(name: "Pages", bundleID: "test.pages") :
            Source(name: "Mail", bundleID: "test.mail")
        if index.isMultiple(of: 5) { clip.title = "Résumé" }
        if index.isMultiple(of: 7) { clip.recognizedText = "Résumé" }
        library.clips[clip.id] = clip
        ordered.append(clip)
        if !clip.inHistory { project.members.append(clip.id) }
    }
    project.members.reverse()
    library.projects = [project]
    let expected = ordered.filter {
        !$0.inHistory && $0.source.name == "Mail" && now.timeIntervalSince($0.date) <= 86400
            && ($0.title == "Résumé" || $0.recognizedText == "Résumé")
    }
    let filter = Filter(query: "mail \"meeting notes\" resume", kind: .text,
                        source: Source(name: "Mail", bundleID: "test.mail"), period: .recent(1), pinnedOnly: true)
    let history = library.results(project: nil, filter: filter, now: now, ordered: ordered)
    let saved = library.results(project: project.id, filter: filter, now: now)
    #expect(history.map(\.id) == expected.map(\.id))
    #expect(saved.map(\.id) == expected.reversed().map(\.id))
}

@MainActor @Test func listRemembersCompactPreferenceAndSelection() throws {
    try withHistory { history, board in
        let id = try #require(history.add(.text("Welcome")))
        history.layout = .compact
        history.filter.query = "wel"
        history.toggleList()
        #expect(history.layout == .list)
        #expect(history.cursor == id)
        #expect(history.filter.query == "wel")
        let reopened = try History(store: history.store, board: board, defaults: history.defaults)
        #expect(reopened.layout == .list)
        reopened.toggleList()
        #expect(reopened.layout == .compact)
        reopened.layout = .cards
        reopened.toggleList()
        reopened.toggleList()
        #expect(reopened.layout == .cards)
    }
}

@MainActor @Test func removingCursorFromMultipleSelectionKeepsRemainingItem() throws {
    try withHistory { history, _ in
        let a = try #require(history.add(.text("One")))
        let b = try #require(history.add(.text("Two")))
        history.select(a)
        history.select(b, toggle: true)
        history.select(b, toggle: true)
        #expect(history.selected == [a])
        #expect(history.cursor == a)
    }
}

@MainActor @Test func shelfFitsAboveDockOnSmallerDisplays() {
    let display = CGRect(x: -1024, y: 80, width: 1024, height: 550)
    for layout in ShelfLayout.allCases {
        let frame = ShelfPanel.placement(in: display, layout: layout)
        #expect(display.contains(frame))
        #expect(frame.minY == display.minY + 10)
    }
    for layout in ShelfLayout.allCases {
        #expect(ShelfPanel.placement(in: display, layout: layout, preferredHeight: 410).height == 410)
        #expect(ShelfPanel.placement(in: display, layout: layout, preferredHeight: 2000).height == 530)
    }
    #expect(ShelfPanel.placement(in: display, layout: .list, preferredHeight: 40).height == 320)
    #expect(ShelfPanel.placement(in: display, layout: .cards, preferredHeight: 40).height == 264)
    #expect(ShelfPanel.placement(in: display, layout: .compact, preferredHeight: 40).height == 194)
    #expect(ShelfPanel.placement(in: display, layout: .compact, preferredHeight: .infinity).height == 224)
}

@MainActor @Test func aSeparatePreviewFitsAboveTheShelfOnEachDisplay() {
    let displays = [NSRect(x: -1024, y: 80, width: 1024, height: 550),
                    NSRect(x: 0, y: 0, width: 1440, height: 900),
                    NSRect(x: 1440, y: -560, width: 640, height: 640)]
    for display in displays {
        for layout in ShelfLayout.allCases {
            for height: CGFloat in [0, 330, 540, 2000] {
                let shelf = ShelfPanel.placement(in: display, layout: layout, preferredHeight: height)
                let frames = ShelfPanel.placePreview(above: shelf, in: display)
                #expect(display.contains(frames.shelf) && display.contains(frames.preview))
                #expect(frames.shelf.minY == shelf.minY && frames.shelf.height <= shelf.height)
                #expect(frames.preview.minY > frames.shelf.maxY && frames.preview.height >= 200)
                #expect(frames.preview.midX == display.midX)
            }
        }
    }
}

@Test func resizingCardsKeepsTheOriginalDefaultsAndFitsNarrowDisplays() {
    let standard = ShelfLayout.cards.cardSize(in: CGSize(width: 720, height: 244))
    let compact = ShelfLayout.compact.cardSize(in: CGSize(width: 720, height: 134))
    #expect(standard == CGSize(width: 244, height: 228))
    #expect(compact == CGSize(width: 203, height: 118))
    let tall = ShelfLayout.cards.cardSize(in: CGSize(width: 480, height: 1200))
    #expect(tall.width > standard.width && tall.width <= 440 && tall.height > standard.height)
}

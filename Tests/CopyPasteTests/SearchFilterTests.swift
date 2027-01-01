import Foundation
import Testing
@testable import CopyPaste

@Test func typedFiltersUseMetadataAndKeepPhrasesForHighlights() {
    var library = Library()
    let target = library.record(sample("Opening day", age: 30))
    library.clips[target]?.source.name = "Café Notes"
    library.clips[target]?.kind = .rich
    let text = library.record(sample("Opening day in rich text", age: 20))
    library.clips[text]?.source.name = "Café Notes"
    let literal = library.record(sample("Opening day app:Notes type:rich", age: 10))
    library.clips[literal]?.kind = .rich
    let filter = Filter(query: "APP:\"cafe notes\" \"opening day\" type:Rich")
    #expect(library.results(project: nil, filter: filter).map(\.id) == [target])
    #expect(filter.search.terms == ["opening day"])
    #expect(library.results(project: nil, filter: Filter(query: "app:Notes type:rich")).map(\.id) == [target])
    #expect(library.results(project: nil, filter: Filter(query: "\"app:Notes\" \"type:rich\"")).map(\.id) == [literal])
    let combined = Filter(query: "app:notes type:\"rich text\" type:text", kind: .text)
    #expect(library.results(project: nil, filter: combined).map(\.id) == [text])
    let twoApps = Filter(query: "app:CopyPaste app:Notes type:rich")
    #expect(library.results(project: nil, filter: twoApps).map(\.id) == [literal, target])
}

@Test func typedFilterSyntaxLeavesLinksCodeAndNonShelfSearchesAlone() {
    let query = "https://example.com app://settings app: type:list is:ready project: \"type:image\""
    #expect(Filter(query: query).search.terms == ["https://example.com", "app://settings", "app:",
                                               "type:list", "is:ready", "project:", "type:image"])
    #expect(SearchQuery("type:pdf app:Mail project:Studio is:pinned").terms ==
            ["type:pdf", "app:Mail", "project:Studio", "is:pinned"])
    var review = ClipMatcher(text: "type:pdf app:Mail")
    let literal = review.matches(sample("type:pdf from app:Mail"))
    let plain = review.matches(sample("pdf from Mail"))
    #expect(literal && !plain)
}

@Test func templateSearchUsesRealFieldsInTheOriginalText() async throws {
    let examples = ["Dear {{Guest name}}", "{{}} and {{ Missing/Name }}", "{{{raw}}}", "{{}} then {{März}}",
                    "{{会場}}", "{{Unclosed", "{{name}}\u{301}", "is:template", "hello {{.bad}}"]
    var library = Library()
    var expected: [UUID] = []
    for (index, text) in examples.enumerated() {
        let clip = sample(text, age: Double(index))
        library.clips[clip.id] = clip
        let fields = try await DraftFields(text)
        if !fields.names.isEmpty { expected.append(clip.id) }
    }
    var image = sample("Screenshot")
    image.kind = .image
    image.recognizedText = "{{Name}}"
    image.title = "Invitation for {{Name}}"
    library.clips[image.id] = image
    var rich = sample("Welcome {{Name}}", age: 20)
    rich.kind = .rich
    rich.inHistory = false
    library.clips[rich.id] = rich
    library.projects = [Project(name: "Replies", color: 2, members: [rich.id])]
    expected.append(rich.id)
    let templates = Filter(query: "is:template")
    #expect(library.results(project: nil, filter: templates).map(\.id) == expected)
    let pinned = Filter(query: "is:pinned is:template welcome")
    #expect(library.results(project: nil, filter: pinned).map(\.id) == [rich.id])
    #expect(pinned.search.terms == ["welcome"])
}

@MainActor @Test func templateMenuSearchUpdatesAfterAddingOrEditingATemplate() async throws {
    try await withAsyncHistory { history in
        let version = history.board.changeCount
        let long = String(repeating: "Studio ", count: 310_000)
        let first = try #require(history.add(.text(long + "{{Guest}}")))
        history.filter.templatesOnly = true
        #expect(history.isSearching && history.filter.hasFilters)
        let second = try #require(history.add(.text("Welcome {{Guest}}")))
        try await waitForSearch(history)
        #expect(history.results.map(\.id) == [second, first])
        try #require(history.replace(second, with: .text("Welcome Maya")))
        #expect(history.selected == [first])
        history.filter.templatesOnly = false
        #expect(history.results.map(\.id) == [second, first])
        #expect(history.board.changeCount == version)
    }
}

@Test func namedProjectsRespectTheOpenProjectAndItsOrder() {
    var library = Library()
    let first = library.record(sample("Pass", age: 30))
    let second = library.record(sample("Ticket", age: 20))
    let third = library.record(sample("Menu", age: 10))
    let gallery = Project(name: "Public Gallery", color: 2, members: [first, second])
    let weekend = Project(name: "Weekend", color: 1, members: [first, third, second])
    library.projects = [gallery, weekend]
    library.expire(before: .distantFuture)
    library.record(sample("project:gallery is:pinned"))
    let named = Filter(query: "project:\"public Gallery\"")
    #expect(library.results(project: nil, filter: named).map(\.id) == [second, first])
    #expect(library.results(project: weekend.id, filter: named).map(\.id) == [first, second])
    #expect(library.results(project: nil, filter: Filter(query: "project:gallery pass")).map(\.id) == [first])
    #expect(library.results(project: nil, filter: Filter(query: "is:pinned")).map(\.id) == [third, second, first])
    #expect(library.results(project: nil, filter: Filter(query: "project:missing", pinnedOnly: true)).isEmpty)
    #expect(library.results(project: nil, filter: Filter(query: "app:CopyPaste")).count == 4)
}

@MainActor @Test func projectFiltersTrackPinsAndRenamesWhileSearching() async throws {
    try await withAsyncHistory { history in
        let first = try #require(history.add(.text(String(repeating: "Studio ", count: 310_000))))
        let second = try #require(history.add(.text("Studio ticket")))
        let project = Project(name: "Weekend", color: 1, members: [first])
        history.change { $0.projects = [project] }
        history.filter.query = "project:week studio"
        #expect(history.isSearching)
        history.change { try $0.addToProject([second], to: project.id) }
        try await waitForSearch(history)
        #expect(history.results.map(\.id) == [second, first])
        history.change { $0.projects[0].name = "Studio" }
        #expect(history.results.isEmpty && history.selected.isEmpty)
        history.filter.query = "is:pinned"
        history.change { $0.projects[0].members = [first] }
        try await waitForSearch(history)
        #expect(history.selected == [first])
        history.change { $0.projects[0].members = [] }
        #expect(history.results.isEmpty && history.selected.isEmpty)
    }
}

import Foundation
import Testing
import os
@testable import CopyPaste

@Test func recentQuickPasteStopsAsSoonAsTheRequestedClipMatches() {
    let rows = Array(repeating: sample("Gallery"), count: 10_000)
    let matcher = ClipMatcher(filter: Filter(query: "gallery"), now: Date())
    let inspected = OSAllocatedUnfairLock(initialState: 0)
    let firstThree = matcher.results(in: rows, limit: 3, eligible: { _ in
        inspected.withLock { $0 += 1 }
        return true
    })
    let count = inspected.withLock { $0 }
    #expect(firstThree.count == 3 && count == 3)
}

@Test func numberedMatchesStayInShelfOrderAcrossSearchPartitions() {
    var library = Library()
    var project = Project(name: "Gallery", color: 2)
    var ordered: [Clip] = []
    for index in 0..<8_005 {
        var clip = sample("Copy \(index)", age: Double(index))
        if index.isMultiple(of: 700) {
            clip.recognizedText = "brunch"
            clip.inHistory = false
            project.members.append(clip.id)
        }
        library.clips[clip.id] = clip
        ordered.append(clip)
    }
    project.members.reverse()
    library.projects = [project]
    let filter = Filter(query: "project:gallery brunch", kind: .text)
    for limit in [1, 2, 9, 20] {
        let matches = library.results(project: nil, filter: filter, ordered: ordered, limit: limit)
        #expect(matches.map(\.id) == Array(project.members.reversed().prefix(limit)))
        let saved = library.results(project: project.id, filter: filter, limit: limit)
        #expect(saved.map(\.id) == Array(project.members.prefix(limit)))
    }
}

@MainActor @Test func quickPasteUsesLiveEditsAndLeavesSearchRunningUntilSuccess() async throws {
    try await withAsyncHistory { history in
        let old = try #require(history.add(.text(String(repeating: "Studio ", count: 310_000))))
        let ticket = try #require(history.add(.text("Studio ticket")))
        history.filter.query = "type:text studio"
        let invitation = try #require(history.add(.text("Studio invitation")))
        #expect(history.isSearching && history.results.isEmpty)
        #expect(history.selectionForPaste() == [invitation])
        #expect(history.selectionForPaste(at: 1) == [ticket])
        history.change { $0.delete([ticket]) }
        #expect(history.selectionForPaste(at: 1) == [old])
        #expect(history.isSearching && history.selected.isEmpty)
        try await waitForSearch(history)
        history.selectAll()
        #expect(history.selectionForPaste() == [invitation, old])
        #expect(history.selectionForPaste(at: 1) == [old])
        history.filter.query = "type:text invitation"
        #expect(history.selectionForPaste(at: 3).isEmpty)
        #expect(!history.isSearching && history.results.map(\.id) == [invitation])
    }
}

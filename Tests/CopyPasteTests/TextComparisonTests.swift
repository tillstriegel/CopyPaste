import Foundation
import Testing
@testable import CopyPaste

@Test func comparisonKeepsChangePositionsInBothOriginalTexts() async throws {
    let first = "Meet at the west entrance at 9:15."
    let second = "Meet at the east entrance at 9:30."
    let result = try await TextComparison(first, second)
    #expect(result.changes.map { (first as NSString).substring(with: $0.first) } == ["west", "15"])
    #expect(result.changes.map { (second as NSString).substring(with: $0.second) } == ["east", "30"])
    #expect(!result.grouped)
    let same = try await TextComparison(first, first)
    #expect(same.changes.isEmpty)
}

@Test func comparisonMatchesExactUnicodeAndKeepsInsertionsAligned() async throws {
    let pairs = [
        ("", "Hello!"), ("Welcome", ""), ("The doors open", "The gallery doors open"),
        ("Lunch\r\nat noon.", "Lunch\nat noon."),
        ("👩🏼‍🏫 in Köln", "👩🏻‍🏫 in Ko\u{308}ln"), ("日光 東京 🇯🇵", "東京 🗼"),
        ("A B A B", "B A B A"), ("\tA  B\nC", "\tA B\n\nC")
    ]
    for (first, second) in pairs {
        let changes = try await TextComparison(first, second).changes
        try #require(!changes.isEmpty)
        let updated = NSMutableString(string: first)
        let original = NSMutableString(string: second)
        for change in changes.reversed() {
            try #require(Range(change.first, in: first) != nil && Range(change.second, in: second) != nil)
            updated.replaceCharacters(in: change.first, with: (second as NSString).substring(with: change.second))
            original.replaceCharacters(in: change.second, with: (first as NSString).substring(with: change.first))
        }
        #expect((updated as String).utf8.elementsEqual(second.utf8))
        #expect((original as String).utf8.elementsEqual(first.utf8))
    }
}

@Test func comparisonBoundsLargeChangesWithoutLosingCommonPassages() async throws {
    let start = String(repeating: "Same line.\n", count: 6_000)
    let original = String(repeating: "a!", count: 800)
    let revision = String(repeating: "b?", count: 800)
    let end = "\nNo further changes."
    let result = try await TextComparison(start + original + end, start + revision + end)
    let range = NSRange(location: start.utf16.count, length: original.utf16.count)
    #expect(result.grouped && result.changes == [.init(first: range, second: range)])
    let smallEdit = try await TextComparison(start + "north" + end, start + "south" + end)
    #expect(!smallEdit.grouped && smallEdit.changes.count == 1)
    await #expect(throws: AppError.self) {
        try await TextComparison(String(repeating: "🪁", count: 128 * 1_024), "x")
    }
}

import Foundation
import Testing
@testable import CopyPaste

@Test func ordinaryTextScrollsInOnePiece() {
    for string in ["", "短い", String(repeating: "paragraph without a line break", count: 100),
                   String(repeating: "One line.\r\nTwo lines.\n", count: 14_000)] {
        let text = string as NSString
        let parts = PreviewParts(text)
        #expect(parts.ranges == [NSRange(location: 0, length: text.length)])
    }
}

@Test func oneLongParagraphAmongShortOnesCanStillBeReadInParts() {
    let rows = String(repeating: "Short.\n", count: 6_000)
    let line = String(repeating: "A few words. ", count: 5_200)
    let text = (rows + line + "\n" + rows) as NSString
    let parts = PreviewParts(text)
    #expect(parts.ranges.count > 1)
    #expect(parts.ranges.dropLast().allSatisfy { text.substring(with: $0).last?.isWhitespace == true })
}

@Test func longLinePartsPreserveCharactersAndEveryByte() throws {
    let edge = 32 * 1_024
    for character in ["👨‍👩‍👧‍👦", "🇩🇪", "e\u{301}", "\r\n", "🙋🏽‍♀️", "क्‍ष"] {
        let string = String(repeating: "a", count: edge - 1) + character + String(repeating: "é", count: edge * 3)
        let text = string as NSString
        let parts = PreviewParts(text)
        try #require(parts.ranges.count > 1)
        var rebuilt = ""
        for (index, range) in parts.ranges.enumerated() {
            #expect(range.length > 0)
            #expect(parts.index(of: range) == index)
            #expect(Range(range, in: string) != nil, "Broken character \(character)")
            rebuilt += text.substring(with: range)
        }
        #expect(rebuilt.utf8.elementsEqual(string.utf8))
    }
}

@Test func phraseAtPartBoundaryIsVisibleWithoutBreakingTheFollowingPart() throws {
    let string = String(repeating: "a", count: 32 * 1_024 - 3) + "quiet café" + String(repeating: "b", count: 64 * 1_024)
    let text = string as NSString
    let parts = PreviewParts(text)
    let match = try #require(PreviewMatches(SearchQuery("\"quiet cafe\""), in: string).current)
    let index = parts.index(of: match)
    let range = parts.range(at: index, showing: match)
    #expect(NSMaxRange(parts.ranges[index]) < NSMaxRange(match))
    #expect(text.substring(with: range).hasSuffix("quiet café"))
    #expect(parts.range(at: index + 1, showing: match) == parts.ranges[index + 1])
    #expect(parts.range(at: index, showing: NSRange(location: 0, length: text.length)) == parts.ranges[index])
}

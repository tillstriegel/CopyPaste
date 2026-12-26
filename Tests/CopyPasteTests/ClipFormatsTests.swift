import AppKit
import Testing
@testable import CopyPaste

@Test func showRGBForSixDigitHexColors() {
    let clip = Capture.text("#00bAfF").clip
    #expect(clip.kind == .color)
    #expect(clip.color?.rgb == "rgb(0, 186, 255)")
    #expect(HexColor("#ffffff")?.rgb == "rgb(255, 255, 255)")
    for text in ["#FFF", "#ff00ff00", "123456", "#+abcd1", "#ABCDGH", "🎨"] {
        #expect(HexColor(text) == nil)
    }
}

@Test func cleanLinkPreservesTheExactRemainingQueryAndFragment() {
    let original = "https://example.org/a%2Fb?utm_source=x&k=a+b&gclid=y&k=%2b%20&flag&empty=&v=a=b#here?fbclid=z"
    let clip = Capture.text(original).clip
    #expect(clip.cleanLink == "https://example.org/a%2Fb?k=a+b&k=%2b%20&flag&empty=&v=a=b#here?fbclid=z")
    #expect(clip.text == original)
    #expect(Capture.text("https://example.org/?%75tm_medium=a&FBCLID=b#home").clip.cleanLink == "https://example.org/#home")
    #expect(Capture.text("https://example.org/?utm_campaign=x").clip.cleanLink == "https://example.org/")
    for text in ["https://example.org/?ref=10&utm_custom=x", "https://example.org/#?utm_source=a",
                 "https://example.org/?content=utm_source=x", "Meet at https://example.org/?gclid=a"] {
        #expect(Capture.text(text).clip.cleanLink == nil)
    }
}

@MainActor @Test func copyingCleanLinkKeepsTheOriginalAndRecency() throws {
    try withHistory { history, board in
        let url = "https://example.org/?item=1&utm_source=test"
        let id = try #require(history.add(.text(url)))
        history.add(.text("Recent"))
        let before = history.library
        let clean = try #require(history.library.clips[id]?.cleanLink)
        #expect(history.write([id], plain: true, copyOnly: true, asText: clean) != nil)
        #expect(board.string(forType: .string) == "https://example.org/?item=1")
        #expect(history.library == before)
        #expect(try history.capture(id).clip.text == url)
        #expect(history.write([id], plain: false) != nil)
        #expect(board.string(forType: .string) == url)
    }
}

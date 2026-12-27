import AppKit
import Testing
@testable import CopyPaste

@Test func menuMarkersUseCompleteBytesEvenAfterEmbeddedNulls() {
    let clip = Capture.text("Ļ\tø 👩‍💻\0雪\u{2028}{{Name}}").clip
    #expect(clip.hasTextMarker("{{"))
    #expect(clip.hasTextMarker("\t"))
    #expect(clip.hasTextMarker("\u{2028}"))
    #expect(!clip.hasTextMarker("\u{2029}"))
    #expect(!clip.hasTextMarker("\n"))
    #expect(!Capture.text("one { two {").clip.hasTextMarker("{{"))
    #expect(!Capture.text("").clip.hasTextMarker("{{"))
}

@Test func detailsGroupRepeatedFormatsAndMeasureAllSavedBytes() {
    let payload = Payload(items: [
        [Format(type: NSPasteboard.PasteboardType.string.rawValue, data: Data("A".utf8)),
         Format(type: NSPasteboard.PasteboardType.html.rawValue, data: Data("<b>A</b>".utf8)),
         Format(type: "app.format", data: Data(count: 12))],
        [Format(type: NSPasteboard.PasteboardType.string.rawValue, data: Data("漢".utf8)),
         Format(type: "other.format", data: Data(count: 3))]
    ])
    let summary = ClipFormats(Capture.describe(payload, source: .local))
    #expect(summary.items == 2 && summary.bytes == 27)
    #expect(summary.rows.map(\.name) == ["Other app data", "HTML", "Plain text"])
    #expect(summary.rows.map(\.bytes) == [15, 8, 4])
    #expect(summary.rows.map(\.count) == [2, 1, 2])
}

@Test func detailsCountComposedCharactersWordsAndPastedLines() async throws {
    let counts = try await TextCounts("Cafe\u{301} noir\r\n\r\nCall 🧑‍🍳\n")
    #expect(counts.characters == 18)
    #expect(counts.words == 3)
    #expect(counts.lines == 3)

    let large = String(repeating: "first and last\r\n", count: 40_000)
    let result = try await TextCounts(large)
    #expect(result.characters == 600_000 && result.words == 120_000 && result.lines == 40_000)
}

@MainActor @Test func detailsDoNotUseDataFromAReplacementOrTouchTheClipboard() async throws {
    try await withAsyncHistory { history in
        let version = history.board.changeCount
        let original = Capture.text("Example")
        let id = try #require(history.add(original))
        history.replace(id, with: .text("Different"))
        await #expect(throws: AppError.damagedItem) {
            try await history.reader.formats(for: original.clip)
        }
        let current = try #require(history.library.clips[id])
        let summary = try await history.reader.formats(for: current)
        #expect(summary.bytes == 9 && summary.rows.first?.name == "Plain text")
        #expect(history.board.changeCount == version && history.library.clips[id]?.lastPasted == nil)
    }
}

@MainActor @Test func skippingAGroupedPreviewDoesNotBlockTheNextRead() async throws {
    try await withAsyncHistory { history in
        let payload = Payload(items: [Capture.text("First").payload.items[0], Capture.text("Second").payload.items[0]])
        var old = Capture.describe(payload, source: .local).clip
        old.text = "First"
        let id = try #require(history.add(Capture(clip: old, payload: payload)))
        let skipped = Task { try await history.reader.capture(for: old) }
        skipped.cancel()
        await #expect(throws: CancellationError.self) { try await skipped.value }
        let preview = try await history.reader.capture(for: old)
        #expect(preview.clip.text == "First\nSecond")
        #expect(try await history.reader.formats(for: old).text == "First\nSecond")
        #expect(preview.clip == (try history.capture(id)).clip)
        #expect(preview.payload == payload && history.library.clips[id] == old)
    }
}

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

@Test func linkPartsKeepRepeatedKeysEscapesAndFlagsSeparate() throws {
    let address = "https://museum.example.org:8443/a%2Fb/?k=A+B&k=a%26b&%75tm_medium=mail&flag&empty=&v=a=b#here?fbclid=z"
    let clip = Capture.text(address).clip
    let link = try #require(LinkParts(clip))
    #expect(link.host == "museum.example.org" && link.port == 8443)
    #expect(link.path == "/a%2Fb/" && link.fragment == "here?fbclid=z")
    #expect(link.parameters.map(\.name) == ["k", "k", "%75tm_medium", "flag", "empty", "v"])
    #expect(link.parameters.map(\.value) == ["A+B", "a%26b", "mail", nil, "", "a=b"])
    #expect(link.parameters.filter(\.tracking).map(\.name) == ["%75tm_medium"])
    #expect(link.cleanLink == "https://museum.example.org:8443/a%2Fb/?k=A+B&k=a%26b&flag&empty=&v=a=b#here?fbclid=z")
    #expect(clip.cleanLink == link.cleanLink && clip.text == address)
}

@Test func linkPartsUseTheDestinationHostAndDoNotInterpretAFragmentAsAQuery() throws {
    let link = try #require(LinkParts(Capture.text("https://name@example.org/#ref?utm_source=x").clip))
    #expect(link.host == "example.org" && link.port == nil)
    #expect(link.parameters.isEmpty && link.cleanLink == nil)
    #expect(link.fragment == "ref?utm_source=x")
    #expect(LinkParts(Capture.text("A note about example.org").clip) == nil)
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

import AppKit
import Testing
import UniformTypeIdentifiers
@testable import CopyPaste

@MainActor @Test func roundTrip() throws {
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let custom = Format(type: "org.example.data", data: Data([0, 5, 12, 255]))
    let input = Payload(items: [Capture.text("Grüße").payload.items[0] + [custom]])
    #expect(board.writeObjects(input.pasteboardItems))
    let capture = try #require(try Capture.read(board, source: .local, excluded: []))
    #expect(capture.clip.text == "Grüße")
    #expect(capture.payload.items.first?.contains(custom) == true)
    #expect(try Capture.read(board, source: .local, excluded: [Source.local.bundleID]) == nil)
    try Payload.write(to: board) { try Payload.output([capture, Capture.text("Ω")], plain: true) }
    #expect(board.string(forType: .string) == "Grüße\nΩ")
    #expect(board.data(forType: .init(custom.type)) == nil)
    #expect(try Capture.read(board, source: .local, excluded: []) == nil)
}

@MainActor @Test func aRejectedFormatLeavesTheClipboardIntactAndAllowsAnExplicitPlainPaste() throws {
    try withHistory { history, board in
        let version = board.changeCount
        let text = Capture.text("Visible text")
        let unsupported = Format(type: "Unsupported format name", data: Data([1, 2]))
        let payload = Payload(items: [text.payload.items[0] + [unsupported]])
        let capture = Capture.describe(payload, source: .local)
        let id = try #require(history.add(capture))
        let other = try #require(history.add(.text("Newer")))
        history.stack.add([id])
        #expect(!history.takeFromStack(nil))
        #expect(history.stackError != nil && history.stack.ids == [id])
        #expect(history.write([id], plain: false) == nil)
        #expect(throws: AppError.self) { try history.dragItems([id], at: .zero) }
        #expect(board.changeCount == version && history.results.first?.id == other)
        #expect(history.write([id], plain: true) != nil)
        #expect(board.string(forType: .string) == text.clip.text)
        #expect(try history.capture(id).payload == payload)
    }
}

@MainActor @Test func aNewCopyDuringPastePreparationIsNotOverwritten() throws {
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let earlier = Capture.text("Earlier selection")
    #expect(throws: Capture.clipboardChanged) {
        try Payload.write(to: board) {
            let items = try Payload.output([earlier], plain: false)
            board.clearContents()
            board.setString("Newer copy", forType: .string)
            return items
        }
    }
    #expect(board.string(forType: .string) == "Newer copy")
    try Payload.write(to: board) { try Payload.output([earlier], plain: false) }
    #expect(board.string(forType: .string) == "Earlier selection")
}

@MainActor @Test func clipboardTextMatchesTheSystemAndRetainsTheOriginalBytes() throws {
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    for text in ["\u{feff}Title", "e\u{301}👨‍👨‍👧‍👦", "Line one\r\n二行目", "a\0b",
                 String(repeating: "Café de Flore — 猫. 🐦\n", count: 8_000)] {
        let data = Data(text.utf8)
        board.clearContents()
        try #require(board.setData(data, forType: .string))
        let expected = try #require(board.string(forType: .string))
        let copy = try #require(try Capture.read(board, source: .local, excluded: []))
        #expect(copy.clip.text.utf8.elementsEqual(expected.utf8))
        #expect(copy.clip.detail == "\(expected.count.formatted()) characters")
        try Payload.write(to: board) { try Payload.output([copy], plain: false) }
        #expect(board.data(forType: .string) == data)
        try Payload.write(to: board) { try Payload.output([copy], plain: true) }
        #expect(board.string(forType: .string)?.utf8.elementsEqual(expected.utf8) == true)
    }
}

@Test func largeTextShowsItsSizeAndKeepsTheOriginalSpelling() {
    let text = String(repeating: "Cafe\u{301} 🧑‍🍳\r\n", count: 40_000)
    let copy = Capture.text(text)
    #expect(copy.clip.kind == .text)
    #expect(copy.clip.detail == ByteCountFormatter.string(fromByteCount: Int64(text.utf8.count), countStyle: .file))
    #expect(copy.clip.text.utf8.elementsEqual(text.utf8))
    #expect(Capture.text("🧑‍🍳").clip.detail == "1 character")
    #expect(Capture.text("e\u{301}\r\n").clip.detail == "2 characters")
}

@MainActor @Test func anEmptyTextFormatDoesNotHideTheCopiedURL() throws {
    let address = "https://example.org/notes"
    let payload = Payload(items: [[
        Format(type: NSPasteboard.PasteboardType.string.rawValue, data: Data()),
        Format(type: NSPasteboard.PasteboardType.URL.rawValue, data: Data(address.utf8))
    ]])
    let copy = Capture.describe(payload, source: .local)
    #expect(copy.clip.kind == .link && copy.clip.text == address)
    let items = try Payload.output([copy], plain: true)
    #expect(items.first?.string(forType: .string) == address)
    #expect(items.first?.data(forType: .URL) == nil)
}

@MainActor @Test func privacyMarkers() throws {
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    for type in Capture.privateTypes {
        board.clearContents()
        board.setString("ignore", forType: .string)
        board.setData(Data(), forType: .init(type))
        #expect(try Capture.read(board, source: .local, excluded: []) == nil, "marker \(type)")
    }
}

@MainActor @Test func classification() {
    #expect(Capture.text("https://example.org").clip.kind == .link)
    #expect(Capture.text("#a1b2c3").clip.kind == .color)
    #expect(Capture.text("javascript:alert(1)").clip.kind == .text)
    #expect(Capture.text("https://example.org more").clip.kind == .text)
    let files = Payload(items: ["A", "B"].map {
        [Format(type: NSPasteboard.PasteboardType.fileURL.rawValue, data: Data("file:///tmp/\($0)".utf8))]
    })
    let capture = Capture.describe(files, source: .local)
    #expect(capture.clip.text == "A\nB")
    #expect(capture.clip.kind == .file)
}

@MainActor @Test func pasteFilesInOrder() throws {
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let urls = ["One.txt", "Two.pdf"].map { URL(fileURLWithPath: "/tmp/\($0)") }
    #expect(board.writeObjects(urls as [NSURL]))
    let copy = try #require(try Capture.read(board, source: .local, excluded: []))
    #expect(copy.clip.kind == .file)
    try Payload.write(to: board) { try Payload.output([copy], plain: false) }
    let pasted = board.pasteboardItems?.compactMap { $0.string(forType: .fileURL) }
    #expect(pasted == urls.map(\.absoluteString))
}

@MainActor @Test func richTextAndPlainPaste() throws {
    let rich = NSAttributedString(string: "Styled", attributes: [.font: NSFont.boldSystemFont(ofSize: 19)])
    let rtf = try #require(rich.rtf(from: NSRange(location: 0, length: rich.length), documentAttributes: [:]))
    let payload = Payload(items: [[Format(type: NSPasteboard.PasteboardType.rtf.rawValue, data: rtf)]])
    let capture = Capture.describe(payload, source: .local)
    #expect(capture.clip.kind == .rich)
    #expect(capture.clip.text == "Styled")
    let original = try Payload.output([capture], plain: false)
    #expect(original.first?.data(forType: .rtf) == rtf)
    let stripped = try Payload.output([capture], plain: true)
    #expect(stripped.first?.string(forType: .string) == "Styled")
    #expect(stripped.first?.data(forType: .rtf) == nil)
    let joined = try Payload.output([capture, .text("Next")], plain: false)
    #expect(joined.first?.data(forType: .rtf) != nil)
    #expect(joined.first?.string(forType: .string) == "Styled\nNext")
}

@MainActor @Test func tableOnlyCopiesSupportSearchStackAndNativePaste() throws {
    let columns = ["Søren", "Wohnort", "猫", "Köln"]
    let examples: [(UTType, String.Encoding, String, PasteStack.Split, String)] = [
        (.utf8TabSeparatedText, .utf8, "\t", .cells, "Tab-separated text"),
        (.tabSeparatedText, .utf16, "\t", .cells, "Tab-separated text"),
        (.commaSeparatedText, .utf8, ",", .commas, "CSV"),
        (.delimitedText, .utf8, ";", .semicolons, "Delimited text"),
        (.plainText, .utf8, "\t", .cells, "Plain text")
    ]
    for (type, encoding, delimiter, mode, name) in examples {
        try withHistory { history, board in
            let text = columns.joined(separator: delimiter)
            let bytes = try #require(text.data(using: encoding))
            let format = NSPasteboard.PasteboardType(type.identifier)
            board.clearContents()
            try #require(board.setData(bytes, forType: format))
            history.poll(source: .local)
            let clip = try #require(history.results.first)
            #expect(clip.kind == .text && clip.text == text)
            #expect(try ClipFormats(history.capture(clip.id)).rows.first?.name == name)
            history.filter.query = "Köln"
            #expect(history.results.first?.id == clip.id)
            #expect(history.splitIntoStack(clip.id, by: mode))
            #expect(history.stack.entries.compactMap(\.fragment) == columns)
            #expect(history.write([clip.id], plain: true) != nil)
            #expect(board.string(forType: .string) == text)
            #expect(history.write([clip.id], plain: false) != nil)
            #expect(board.data(forType: format) == bytes)
        }
    }
}

@Test func tableFallbackRequiresValidTextAndRespectsTheStandardString() throws {
    let csv = UTType.commaSeparatedText.identifier
    let data = Data("\u{FEFF}Name,City".utf8)
    let table = Format(type: csv, data: data)
    let plain = Capture.text("Visible").payload.items[0]
    let mixed = Capture.describe(Payload(items: [[table] + plain]), source: .local)
    #expect(mixed.clip.text == "Visible")
    let capture = Capture.describe(Payload(items: [[table]]), source: .local)
    #expect(capture.clip.text == "Name,City")
    let utf32 = Data([0xFF, 0xFE, 0, 0, 65, 0, 0, 0])
    for bytes in [Data([0xC3, 0x28]), Data([0xFF, 0xFE, 65, 0, 66]), Data([1, 0, 2, 0]), utf32] {
        let payload = Payload(items: [[Format(type: csv, data: bytes)]])
        let item = Capture.describe(payload, source: .local)
        #expect(!item.clip.canPasteText)
        #expect(try Payload.output([item], plain: false).first?.data(forType: .init(csv)) == bytes)
    }
}

@MainActor @Test func htmlOnlyCopySupportsSearchPreviewAndPlainPaste() throws {
    try withHistory { history, board in
        let markup = """
        <html><head><title>Window</title><style>body { color: red }</style></head>
        <body><p>Grüße <b>猫</b> &amp; 🐟</p><!-- comment --><p>Two<br>Three</p>
        <div hidden>Hidden</div><script>code()</script><img src="https://example.invalid/icon"></body></html>
        """
        let text = "Grüße 猫 & 🐟\nTwo\nThree"
        board.clearContents()
        #expect(board.setString(markup, forType: .html))
        history.poll(source: .local)
        let clip = try #require(history.results.first)
        #expect(clip.kind == .rich)
        #expect(clip.text == text)
        history.filter.query = "three"
        #expect(history.results.map(\.id) == [clip.id])
        let copy = try history.capture(clip.id)
        #expect(copy.attributedText.string == text)
        #expect(try history.makeDraft([clip.id]).text == text)
        #expect(history.write([clip.id], plain: true) != nil)
        #expect(board.string(forType: .string) == text)
        #expect(board.data(forType: .html) == nil)
        #expect(history.write([clip.id], plain: false) != nil)
        #expect(board.string(forType: .html) == markup)
    }
}

@MainActor @Test func htmlOnlyTableKeepsCellsForPlainPasteAndStack() throws {
    try withHistory { history, board in
        let markup = """
        <table>
        <thead><tr><th>Name</th><th>Note</th><th>City</th></tr></thead>
        <tbody>
        <tr><td><b>Sofie</b></td><td>First<br>Second</td><td>Berlin</td></tr>
        <tr hidden><td>Skip</td><td>these</td><td>values</td></tr>
        <tr><td>A &amp; B</td><td></td><td hidden>Skip</td><td>London</td></tr>
        <tr><td>猫</td><td>Say &quot;hi&quot;</td><td></td></tr>
        </tbody></table>
        """
        let text = "Name\tNote\tCity\nSofie\t\"First\nSecond\"\tBerlin\nA & B\t\tLondon\n猫\t\"Say \"\"hi\"\"\"\t"
        board.clearContents()
        #expect(board.setString(markup, forType: .html))
        history.poll(source: .local)
        let clip = try #require(history.results.first)
        #expect(clip.text == text)
        #expect(try history.makeDraft([clip.id]).text == text)
        var stack = PasteStack()
        try stack.split(clip, by: .cells)
        #expect(stack.entries.compactMap(\.fragment) == [
            "Name", "Note", "City", "Sofie", "First\nSecond", "Berlin", "A & B", "London", "猫", "Say \"hi\""
        ])
        #expect(history.write([clip.id], plain: true) != nil)
        #expect(board.string(forType: .string) == text)
        #expect(history.write([clip.id], plain: false) != nil)
        #expect(board.string(forType: .html) == markup)
    }
}

@MainActor @Test func htmlOnlyListsAndCodeKeepLineBoundaries() throws {
    for (markup, expected) in [
        ("<ul><li>Roses</li><li hidden>Skip</li><li>Gardens<ul><li>Soil</li></ul></li><li><b>Vase</b> flowers</li></ul>",
         "Roses\nGardens\nSoil\nVase flowers"),
        ("<pre><code>  first\n    indented\n\nlast</code></pre>", "  first\n    indented\n\nlast"),
        ("<p>Prices</p><table><tr><td>Tea</td><td>4,80</td></tr></table><p>End</p>", "Prices\nTea\t4,80\nEnd")
    ] {
        let html = Format(type: NSPasteboard.PasteboardType.html.rawValue, data: Data(markup.utf8))
        let capture = Capture.describe(Payload(items: [[html]]), source: .local)
        #expect(capture.clip.text == expected)
        #expect(try Payload.output([capture], plain: true).first?.string(forType: .string) == expected)
    }
}

@MainActor @Test func htmlFallbackRespectsPlainTextAndKeepsNonTextCopiesIntact() throws {
    let html = Format(type: NSPasteboard.PasteboardType.html.rawValue, data: Data("<b>Heading</b>".utf8))
    let body = Capture.text("Body").payload.items[0]
    let explicit = Capture.describe(Payload(items: [body + [html]]), source: .local)
    #expect(explicit.clip.text == "Body")
    let group = Capture.describe(Payload(items: [[html], body]), source: .local)
    #expect(group.clip.canPasteText)
    #expect(group.attributedText.string == "Heading\nBody")
    try withHistory { history, board in
        let payload = Payload(items: [[html]])
        var old = Capture.describe(payload, source: .local).clip
        old.text = ""
        let id = try #require(history.add(Capture(clip: old, payload: payload)))
        let reopened = try History(store: history.store, board: board, defaults: history.defaults)
        #expect(reopened.write([id], plain: true) != nil)
        #expect(board.string(forType: .string) == "Heading")
        #expect(try reopened.store.payload(id) == payload)
    }
    let nested = "Before" + String(repeating: "<span>", count: 180) + "Inside" + String(repeating: "</span>", count: 180)
    for markup in ["<img src='icon'>", "<script>hidden()</script>", nested, String(repeating: "<p>copy</p>", count: 25_000)] {
        let data = Data(markup.utf8)
        let capture = Capture.describe(Payload(items: [[Format(type: html.type, data: data)]]), source: .local)
        #expect(!capture.clip.canPasteText)
        #expect(capture.clip.kind == .other && !capture.clip.text.isEmpty)
        let native = try Payload.output([capture], plain: false)
        #expect(native.first?.data(forType: .html) == data)
    }
}

@MainActor @Test func preserveEveryTextItemAndItsStyleInAGroupedCopy() throws {
    let styled = NSAttributedString(string: "Heading", attributes: [.font: NSFont.boldSystemFont(ofSize: 20)])
    let data = try #require(styled.rtf(from: NSRange(location: 0, length: styled.length), documentAttributes: [:]))
    let heading = Format(type: NSPasteboard.PasteboardType.rtf.rawValue, data: data)
    let body = Capture.text("Body").payload.items[0]
    for (items, text) in [([[heading], body], "Heading\nBody"), ([body, [heading]], "Body\nHeading")] {
        let capture = Capture.describe(Payload(items: items), source: .local)
        #expect(capture.clip.kind == .rich)
        #expect(capture.clip.text == text)
        #expect(capture.attributedText.string == text)
        let native = try Payload.output([capture], plain: false)
        #expect(native.count == 2 && native.compactMap { $0.data(forType: .rtf) } == [data])
        let plain = try Payload.output([capture], plain: true)
        #expect(plain.count == 1 && plain[0].string(forType: .string) == text)
        let combined = try Payload.output([capture, .text("End")], plain: false)
        let rtf = try #require(combined.first?.data(forType: .rtf))
        let result = try #require(NSAttributedString(rtf: rtf, documentAttributes: nil))
        #expect(result.string == text + "\nEnd")
        let offset = (result.string as NSString).range(of: "Heading").location
        try #require(offset != NSNotFound)
        let font = try #require(result.attribute(.font, at: offset, effectiveRange: nil) as? NSFont)
        #expect(NSFontManager.shared.traits(of: font).contains(.boldFontMask))
    }
}

@Test func selectionPreviewRestoresOlderGroupsBeforeJoiningText() async throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = try Store(directory: folder)
    let reader = ClipReader(store: store)
    let caption = Capture.text("Caption")
    let second = Capture.text("Second")
    let end = Capture.text("End")
    let text = Payload(items: caption.payload.items + second.payload.items)
    let file = Format(type: NSPasteboard.PasteboardType.pdf.rawValue, data: Data([1, 2, 3]))
    let mixed = Payload(items: caption.payload.items + [[file]])
    // Earlier libraries could describe both groups as just the first text item.
    var lines = caption.clip
    lines.fingerprint = text.fingerprint
    var group = caption.clip
    group.id = UUID()
    group.fingerprint = mixed.fingerprint
    let library = Library(clips: [lines.id: lines, group.id: group, end.clip.id: end.clip])
    try store.save(from: Library(), to: library,
                   payloads: [lines.id: text, group.id: mixed, end.clip.id: end.payload])
    let value = try await reader.combinedText(for: [lines, end.clip])
    #expect(value == "Caption\nSecond\nEnd")
    await #expect(throws: AppError.self) { try await reader.combinedText(for: [group, end.clip]) }
    #expect(try store.load() == library)
}

@MainActor @Test func mixedCopyKeepsAttachmentsWhenPastedWithTextOrDragged() throws {
    try withHistory { history, board in
        let bytes = Data([46, 99, 10, 4])
        let caption = Capture.text("Caption").payload.items[0]
        let attachment = Format(type: NSPasteboard.PasteboardType.pdf.rawValue, data: bytes)
        let payload = Payload(items: [caption, [attachment]])
        board.clearContents()
        #expect(board.writeObjects(payload.pasteboardItems))
        history.poll(source: .local)
        let clip = try #require(history.results.first)
        #expect(!clip.canPasteText && clip.text.contains("Caption"))
        let id = try #require(history.add(.text("End")))
        for plain in [true, false] {
            #expect(history.write([clip.id, id], plain: plain) != nil)
            let items = try #require(board.pasteboardItems)
            #expect(items.count == 3)
            #expect(items.compactMap { $0.data(forType: .pdf) } == [bytes])
            #expect(items.compactMap { $0.string(forType: .string) } == ["Caption", "End"])
        }
        #expect(try history.dragItems([clip.id, id], at: .zero).count == 3)
        #expect(throws: AppError.self) { try history.makeDraft([clip.id, id]) }
    }
}

@MainActor @Test func existingGroupsWithTextOnlyMetadataDoNotLoseAttachments() throws {
    try withHistory { history, board in
        let body = Capture.text("Quote")
        let file = Format(type: NSPasteboard.PasteboardType.fileURL.rawValue, data: Data("file:///tmp/Invoice.pdf".utf8))
        let payload = Payload(items: [body.payload.items[0], [file]])
        var old = body.clip
        old.fingerprint = payload.fingerprint
        let id = try #require(history.add(Capture(clip: old, payload: payload)))
        let reopened = try History(store: history.store, board: board, defaults: history.defaults)
        #expect(try reopened.capture(id).clip.canPasteText == false)
        #expect(throws: AppError.self) { try reopened.makeDraft([id]) }
        #expect(reopened.write([id], plain: true) != nil)
        #expect(board.pasteboardItems?.last?.string(forType: .fileURL) == "file:///tmp/Invoice.pdf")
        #expect(try reopened.store.payload(id) == payload)
    }
}

@MainActor @Test func imageAndBinaryProjectRoundTrip() async throws {
    try await withAsyncHistory { history in
        let board = history.board
        history.indexImages = false
        let bitmap = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 16, pixelsHigh: 8,
                                                  bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                                  isPlanar: false, colorSpaceName: .deviceRGB,
                                                  bytesPerRow: 0, bitsPerPixel: 0))
        let png = try #require(bitmap.representation(using: .png, properties: [:]))
        let project = Project(name: "Assets", color: 1)
        history.change { $0.projects.append(project) }
        let pdf = Data("%PDF-1.7".utf8)
        for (type, bytes, expected) in [(NSPasteboard.PasteboardType.png, png, Kind.image),
                                        (.pdf, pdf, .pdf), (.init("org.example.native"), Data([1, 4, 9]), .other)] {
            board.clearContents()
            board.setData(bytes, forType: type)
            history.poll(source: .local)
            let clip = try #require(history.results.first)
            #expect(clip.kind == expected)
            if expected == .image { #expect(await history.thumbnail(for: clip) != nil) }
            history.change { $0.pin([clip.id], to: project.id) }
            #expect(history.write([clip.id], plain: false) != nil)
            #expect(board.data(forType: type) == bytes)
        }
        history.prune(clear: true)
        #expect(history.results.isEmpty)
        history.show(project.id)
        #expect(history.results.map(\.kind) == [.image, .pdf, .other])
    }
}

@MainActor @Test func historyIgnoresExcludedSourceMarker() throws {
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    board.setString("hidden", forType: .string)
    board.setString("com.example.vault", forType: .init("org.nspasteboard.source"))
    #expect(try Capture.read(board, source: .local, excluded: ["com.example.vault"]) == nil)
}

@MainActor @Test func aCopyBeforeAnAppSwitchChecksBothAppsAndEntersTheStackOnlyOnce() throws {
    try withHistory { history, board in
        let editor = Source(name: "Editor", bundleID: "org.example.editor")
        let reader = Source(name: "Reader", bundleID: "org.example.reader")
        let vault = Source(name: "Vault", bundleID: "org.example.vault")
        let passwords = Source(name: "Passwords", bundleID: "com.apple.Passwords")
        history.excluded = ["org.example.Vault"]
        history.stack.start()
        @MainActor func copy(_ text: String, from origin: Source, to destination: Source) throws {
            board.clearContents()
            try #require(board.setString(text, forType: .string))
            history.poll(source: destination, leaving: origin)
            history.poll(source: reader)
        }
        try copy("First", from: editor, to: reader)
        try copy("Excluded", from: vault, to: reader)
        try copy("Password", from: passwords, to: editor)
        try copy("Ambiguous", from: reader, to: vault)
        history.paused = true
        try copy("Paused", from: editor, to: reader)
        history.paused = false
        try copy("Second", from: reader, to: editor)
        let saved = try history.store.load()
        #expect(saved.clips.count == 2)
        let stack = history.stack.ids.compactMap { saved.clips[$0] }
        #expect(stack.map(\.text) == ["First", "Second"])
        #expect(stack.map(\.source) == [editor, reader])
    }
}

@MainActor @Test func exclusionsAndPrivacyMarkersApplyAcrossCapitalizationAndStackDrops() throws {
    try withHistory { history, board in
        let drag = NSPasteboard.withUniqueName()
        defer { drag.releaseGlobally() }
        history.excluded = ["org.example.Vault"]
        history.stack.start()
        let vault = Source(name: "Vault", bundleID: "org.example.vault")
        for source in [vault, Source(name: "Passwords", bundleID: "com.apple.passwords")] {
            board.clearContents()
            board.setString("Ignored", forType: .string)
            history.poll(source: source)
        }
        for (marker, value) in [("org.nspasteboard.source", "ORG.EXAMPLE.VAULT\n"),
                                ("ORG.NSPASTEBOARD.SOURCE", "org.example.Vault"),
                                ("org.nspasteboard.concealedtype", "")] {
            let first = NSPasteboardItem()
            first.setString("First", forType: .string)
            let second = NSPasteboardItem()
            second.setString("Second", forType: .string)
            second.setString(value, forType: .init(marker))
            drag.clearContents()
            try #require(drag.writeObjects([first, second]))
            #expect(!history.addDropToStack(drag, source: .local))
        }
        #expect(history.results.isEmpty && history.stack.entries.isEmpty)
        #expect(try history.store.load().clips.isEmpty)
        board.clearContents()
        board.setString("Allowed", forType: .string)
        history.poll(source: Source(name: "Vault", bundleID: "org.example.vault.editor"))
        #expect(history.results.map(\.text) == ["Allowed"] && history.stack.entries.count == 1)
    }
}

@MainActor @Test func laterExcludedItemSkipsEntireClipboardGroup() throws {
    try withHistory { history, board in
        let owner = NSPasteboard.PasteboardType("org.nspasteboard.source")
        let first = NSPasteboardItem()
        first.setString("First", forType: .string)
        first.setString("com.example.editor", forType: owner)
        let second = NSPasteboardItem()
        second.setString("Excluded", forType: .string)
        second.setString("com.example.vault", forType: owner)
        history.excluded = ["com.example.vault"]
        history.stack.start()
        board.clearContents()
        #expect(board.writeObjects([first, second]))
        history.poll(source: .local)
        #expect(history.results.isEmpty)
        #expect(history.stack.entries.isEmpty)
        let saved = try history.store.load()
        #expect(saved.clips.isEmpty)
    }
}

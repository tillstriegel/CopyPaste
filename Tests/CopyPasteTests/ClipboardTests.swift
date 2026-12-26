import AppKit
import Testing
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
    try Payload.write([capture, Capture.text("Ω")], plain: true, to: board)
    #expect(board.string(forType: .string) == "Grüße\nΩ")
    #expect(board.data(forType: .init(custom.type)) == nil)
    #expect(try Capture.read(board, source: .local, excluded: []) == nil)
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
    try Payload.write([copy], plain: false, to: board)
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

@MainActor @Test func imageAndBinaryProjectRoundTrip() throws {
    try withHistory { history, board in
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
            if expected == .image { #expect(history.thumbnail(clip.id) != nil) }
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

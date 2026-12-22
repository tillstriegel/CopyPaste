import AppKit
import Testing
@testable import CopyPaste

@MainActor @Test func roundTrip() throws {
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let custom = Format(type: "org.example.data", data: Data([0, 5, 12, 255]))
    let input = Payload(items: [Capture.text("Grüße").payload.items[0] + [custom]])
    try Payload.write([Capture.describe(input, source: .local)], plain: false, to: board)
    let capture = try #require(try Capture.read(board, source: .local, excluded: []))
    #expect(capture.clip.text == "Grüße")
    #expect(capture.payload.items.first?.contains(custom) == true)
    #expect(try Capture.read(board, source: .local, excluded: [Source.local.bundleID]) == nil)
    try Payload.write([capture, Capture.text("Ω")], plain: true, to: board)
    #expect(board.string(forType: .string) == "Grüße\nΩ")
    #expect(board.data(forType: .init(custom.type)) == nil)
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

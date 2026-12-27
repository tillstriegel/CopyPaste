import AppKit
import Testing
@testable import CopyPaste

@MainActor @Test func dragPreservesEveryFileAndMixedFormatInSelectionOrder() throws {
    try withHistory { history, board in
        let files = NSPasteboard.withUniqueName()
        defer { files.releaseGlobally() }
        let urls = ["Brief.txt", "Proof one.pdf"].map { URL(fileURLWithPath: "/tmp/\($0)") }
        #expect(files.writeObjects(urls as [NSURL]))
        let group = try #require(try Capture.read(files, source: .local, excluded: []))
        let fileID = try #require(history.add(group))
        let textID = try #require(history.add(.text("Caption")))
        let bytes = Data([0, 1, 200, 255])
        let pdf = Payload(items: [[Format(type: NSPasteboard.PasteboardType.pdf.rawValue, data: bytes)]])
        let pdfID = try #require(history.add(.describe(pdf, source: .local)))
        let before = history.library
        let version = board.changeCount

        let items = try history.dragItems([fileID, textID, pdfID], at: .zero)
        let objects = try items.map { try #require($0.item as? NSPasteboardItem) }
        #expect(objects.count == 4)
        #expect(objects.allSatisfy { $0.data(forType: ClipDrag.marker) == Data() })
        files.clearContents()
        #expect(files.writeObjects(objects))
        let dropped = try #require(files.pasteboardItems)
        #expect(dropped.compactMap { $0.string(forType: .fileURL) } == urls.map(\.absoluteString))
        #expect(dropped.compactMap { $0.string(forType: .string) }.contains("Caption"))
        #expect(dropped.last?.data(forType: .pdf) == bytes)
        #expect(history.library == before && board.changeCount == version)
    }
}

@MainActor @Test func dragCombinesTextAndRejectsMissingSelections() throws {
    try withHistory { history, _ in
        let first = try #require(history.add(.text("First")))
        let second = try #require(history.add(.text("Second")))
        let items = try history.dragItems([second, first], at: .zero)
        #expect(items.count == 1)
        let item = try #require(items.first?.item as? NSPasteboardItem)
        #expect(item.string(forType: .string) == "Second\nFirst")
        #expect(throws: AppError.self) { try history.dragItems([first, UUID()], at: .zero) }
    }
}

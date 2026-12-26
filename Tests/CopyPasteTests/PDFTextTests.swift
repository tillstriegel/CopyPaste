import AppKit
import PDFKit
import Testing
@testable import CopyPaste

@MainActor private func pdfCapture(_ pages: [String], allowCopy: Bool = true) throws -> Capture {
    let data = NSMutableData()
    var box = CGRect(x: 0, y: 0, width: 440, height: 320)
    let consumer = try #require(CGDataConsumer(data: data))
    let owner = UUID().uuidString.replacingOccurrences(of: "-", with: "")
    let restricted: [CFString: Any] = [kCGPDFContextOwnerPassword: owner, kCGPDFContextAllowsCopying: false]
    let context = try #require(CGContext(consumer: consumer, mediaBox: &box, allowCopy ? nil : restricted as CFDictionary))
    for page in pages {
        context.beginPDFPage(nil)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        (page as NSString).draw(at: CGPoint(x: 15, y: 240), withAttributes: [.font: NSFont.systemFont(ofSize: 20)])
        NSGraphicsContext.restoreGraphicsState()
        context.endPDFPage()
    }
    context.closePDF()
    let payload = Payload(items: [[Format(type: NSPasteboard.PasteboardType.pdf.rawValue, data: data as Data)]])
    return Capture.describe(payload, source: .local)
}

@MainActor @Test func extractPDFTextInPageOrderWithoutReplacingTheDocument() async throws {
    try await withAsyncHistory { history in
        let project = Project(name: "Garden", color: 2)
        history.change { $0.projects = [project] }
        let pdf = try pdfCapture(["First page", "Orchid on page two"])
        let original = try #require(history.add(pdf, to: project.id))
        history.show(project.id)
        let version = history.board.changeCount
        await history.recognize(original, extract: true)
        try #require(history.results.count == 2)
        let text = try #require(history.library.clips[original]?.recognizedText)
        #expect(text == "First page\nOrchid on page two")
        #expect(history.results[1].text == text && history.results[1].kind == .text)
        #expect(try history.capture(original).payload == pdf.payload)
        #expect(try history.makeDraft([original]).text == text)
        #expect(history.board.changeCount == version)
        history.undo()
        #expect(history.results.map(\.id) == [original])
        history.filter.query = "orchid"
        #expect(history.results.map(\.id) == [original])
        #expect(try history.store.load() == history.library)
    }
}

@MainActor @Test func newPDFTextIsOnlyIndexedWhenEnabled() async throws {
    try await withAsyncHistory { history in
        let first = try pdfCapture(["First document"])
        let a = try #require(history.add(first))
        #expect(!history.indexPDFs && history.indexImages)
        await history.recognize(a, extract: false)
        #expect(history.library.clips[a]?.recognizedText == "")
        history.indexPDFs = true
        history.indexImages = false
        let second = try pdfCapture(["Second document"])
        let b = try #require(history.add(second))
        for _ in 0..<100 {
            if history.library.clips[b]?.recognizedText == "Second document" { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        let reopened = try History(store: history.store, board: history.board, defaults: history.defaults)
        #expect(reopened.indexPDFs && !reopened.indexImages)
        reopened.filter.query = "document"
        #expect(reopened.results.map(\.id) == [b])
        #expect(try reopened.makeDraft([b]).text == "Second document")
        #expect(try reopened.capture(b).payload == second.payload)
        reopened.indexPDFs = false
        let c = try #require(reopened.add(try pdfCapture(["Third document"])))
        await reopened.recognize(c, extract: false)
        #expect(reopened.results.map(\.id) == [b])
    }
}

@MainActor @Test func aPDFWithCopyingDisabledIsNotIndexedOrExtracted() async throws {
    try await withAsyncHistory { history in
        let pdf = try pdfCapture(["Reserved"], allowCopy: false)
        let data = try #require(pdf.payload.pdfData)
        let document = try #require(PDFDocument(data: data))
        try #require(!document.allowsCopying)
        history.indexPDFs = true
        let id = try #require(history.add(pdf))
        await history.recognize(id, extract: true)
        #expect(history.library.clips[id]?.recognizedText == "")
        #expect(history.notice == "This PDF does not allow text extraction.")
        #expect(history.results.count == 1 && history.results.first?.canUsePasteSpecial == false)
        #expect(try history.capture(id).payload == pdf.payload)
    }
}

@MainActor @Test func emptyPDFDoesNotCreateAnEmptyClip() async throws {
    try await withAsyncHistory { history in
        let pdf = try pdfCapture([""])
        let id = try #require(history.add(pdf))
        await history.recognize(id, extract: true)
        #expect(history.results.map(\.id) == [id])
        #expect(history.notice == "No selectable text found in this PDF.")
    }
}

@MainActor @Test func clearingHistoryDuringExtractionDoesNotRecreateACopyFromAPinnedOriginal() async throws {
    try await withAsyncHistory { history in
        let project = Project(name: "Keep", color: 2)
        history.change { $0.projects = [project] }
        let payload = try pdfCapture(["Archived text"])
        let source = try #require(history.add(payload, to: project.id))
        let clear = Task { @MainActor in history.prune(clear: true) }
        await history.recognize(source, extract: true)
        await clear.value
        #expect(history.results.isEmpty && history.library.clips.count == 1)
        #expect(history.library.clips[source]?.recognizedText == "")
        #expect(history.library.projects.first?.members == [source])
        #expect(try history.store.payload(source) == payload.payload)
        #expect(!history.canUndo && !history.canRedo)
    }
}

@MainActor @Test func clearedPinnedPDFsLeaveTheAutomaticIndexQueue() async throws {
    try await withAsyncHistory { history in
        let project = Project(name: "Keep", color: 2)
        history.change { $0.projects = [project] }
        history.indexPDFs = true
        let first = try #require(history.add(try pdfCapture(["First"]), to: project.id))
        history.prune(clear: true)
        let second = try #require(history.add(try pdfCapture(["Second"])))
        for _ in 0..<100 {
            if history.library.clips[second]?.recognizedText == "Second" { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        let saved = try history.store.load()
        #expect(saved.clips[second]?.recognizedText == "Second")
        #expect(saved.clips[first]?.recognizedText == "" && saved.clips[first]?.inHistory == false)
    }
}

import AppKit
import PDFKit
import Testing
@testable import CopyPaste

@MainActor func pdfCapture(_ pages: [String], allowCopy: Bool = true) throws -> Capture {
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

@MainActor private func finishIndexing(_ history: History) async throws {
    for _ in 0..<100 {
        if history.mediaIndex.remaining == 0 { return }
        try await Task.sleep(for: .milliseconds(50))
    }
    try #require(history.mediaIndex.remaining == 0)
}

@MainActor @Test func importedProjectsUseThisMacIndexPreferences() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        .appendingPathExtension(ProjectFile.fileExtension)
    defer { try? FileManager.default.removeItem(at: url) }
    try await withAsyncHistory { history in
        let project = Project(name: "Print", color: 2)
        history.change { $0.projects = [project] }
        let id = try #require(history.add(try pdfCapture(["Local print sample"]), to: project.id))
        history.change { $0.clips[id]?.recognizedText = "Index from another Mac" }
        try await ProjectFile.export(project.id, in: history.library, store: history.store, to: url)
        let file = try await ProjectFile.read(from: url)
        for enabled in [false, true] {
            history.indexPDFs = enabled
            try #require(history.importProject(file))
            let imported = try #require(history.cursor)
            try await finishIndexing(history)
            let text = try #require(history.library.clips[imported]?.recognizedText)
            #expect(text == (enabled ? "Local print sample" : ""))
            history.undo()
            #expect(history.library.clips[imported] == nil)
        }
    }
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
        try await finishIndexing(history)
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
        try await finishIndexing(history)
        let saved = try history.store.load()
        #expect(saved.clips[second]?.recognizedText == "Second")
        #expect(saved.clips[first]?.recognizedText == "" && saved.clips[first]?.inHistory == false)
    }
}

@MainActor @Test func indexOlderCopiesIncludesPinnedPDFsAndCountsOnlyReviewedItems() async throws {
    try await withAsyncHistory { history in
        let project = Project(name: "Keep", color: 2)
        history.change { $0.projects = [project] }
        let oldPDF = try pdfCapture(["Archived orchids"])
        let old = try #require(history.add(oldPDF, to: project.id))
        history.prune(clear: true)
        let restricted = try #require(history.add(try pdfCapture(["Reserved"], allowCopy: false)))
        let blank = try #require(history.add(try pdfCapture([""])))
        let version = history.board.changeCount
        #expect(history.unindexedMedia.isEmpty)
        history.indexPDFs = true
        #expect(history.unindexedMedia == [blank, restricted, old])
        history.mediaIndex.enqueue(history.unindexedMedia, in: history, report: true)
        let recent = try #require(history.add(try pdfCapture(["New item"])))
        try await finishIndexing(history)
        #expect(history.mediaIndex.summary == "Indexed 1 of 3 items.")
        #expect(history.indexedMedia == [old, recent] && history.unindexedMedia == [blank, restricted])
        #expect(history.library.clips[old]?.inHistory == false && history.library.clips.count == 4)
        #expect(try history.capture(old).payload == oldPDF.payload)
        #expect(history.board.changeCount == version && history.notice == nil)
        let reopened = try History(store: history.store, board: history.board, defaults: history.defaults)
        reopened.filter.query = "orchids"
        #expect(reopened.results.map(\.id) == [old])
    }
}

@MainActor @Test func stoppingAnIndexScanAllowsTheNextCopyAndLeavesOlderItemsAlone() async throws {
    try await withAsyncHistory { history in
        let old = try #require(history.add(try pdfCapture(["Earlier item"])))
        history.indexPDFs = true
        history.mediaIndex.enqueue(history.unindexedMedia, in: history, report: true)
        history.mediaIndex.stop()
        let recent = try #require(history.add(try pdfCapture(["Next copy"])))
        try await finishIndexing(history)
        #expect(history.indexedMedia == [recent] && history.unindexedMedia == [old])
        #expect(history.mediaIndex.summary == nil)
        history.mediaIndex.enqueue([old], in: history)
        history.indexPDFs = false
        try await finishIndexing(history)
        #expect(history.indexedMedia == [recent] && history.unindexedMedia.isEmpty)
    }
}

@MainActor @Test func removingTheIndexPreservesBothThePDFAndTheExtractedClip() async throws {
    try await withAsyncHistory { history in
        let original = try pdfCapture(["Orchid"])
        let first = try #require(history.add(original))
        await history.recognize(first, extract: true)
        let other = try #require(history.add(try pdfCapture(["Unfinished"])))
        let saved = history.library
        let version = history.board.changeCount
        #expect(!history.clearIndex { _ in false })
        #expect(history.library == saved && history.canUndo)
        let clear = Task { @MainActor in history.clearIndex { $0 == 1 } }
        await history.recognize(other, extract: true)
        #expect(await clear.value)
        #expect(history.indexedMedia.isEmpty && !history.canUndo && !history.canRedo)
        #expect(history.library.clips.count == 3 && history.board.changeCount == version)
        #expect(try history.capture(first).payload == original.payload)
        let reopened = try History(store: history.store, board: history.board, defaults: history.defaults)
        reopened.filter.query = "orchid"
        #expect(reopened.results.map(\.kind) == [.text])
    }
}

@MainActor @Test func anIndexChangeDuringConfirmationRequiresAnotherReview() async throws {
    try await withAsyncHistory { history in
        let first = try #require(history.add(try pdfCapture(["Orchid"])))
        await history.recognize(first, extract: true)
        let removed = history.clearIndex { _ in
            history.change { $0.clips[first]?.recognizedText = "Updated" }
            return true
        }
        #expect(!removed && history.canUndo)
        #expect(try history.store.load().clips[first]?.recognizedText == "Updated")
        #expect(history.notice == "The index changed. Review the items again.")
    }
}

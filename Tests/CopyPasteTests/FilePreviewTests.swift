import AppKit
import Testing
@testable import CopyPaste

@Test func quickLookRequiresAnAvailableLocalFile() async throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: folder) }
    let file = folder.appendingPathComponent("Preview — 50% complete.txt")
    try "Local sample".write(to: file, atomically: true, encoding: .utf8)
    #expect(await FileInspection.canRead(file))
    try FileManager.default.moveItem(at: file, to: folder.appendingPathComponent("Moved.txt"))
    #expect(!(await FileInspection.canRead(file)))
    for address in ["https://example.invalid", "file://example.invalid/tmp/test", "file:relative.txt", "file:///tmp/a%00b"] {
        let url = try #require(URL(string: address))
        #expect(!url.isLocalFileReference)
    }
}

@MainActor @Test func fileCommandsRequireLocalPathsForTheEntireGroup() throws {
    func item(_ raw: String) -> [Format] {
        [Format(type: NSPasteboard.PasteboardType.fileURL.rawValue, data: Data(raw.utf8))]
    }

    let local = item("file:///tmp/50%25%20complete%3F.txt")
    let folder = item("file://localhost/tmp/Subfolder/")
    let accepted = Capture.describe(Payload(items: [local, folder]), source: .local)
    #expect(accepted.clip.kind == .file)
    #expect(accepted.payload.fileURLs.map(\.path) == ["/tmp/50% complete?.txt", "/tmp/Subfolder"])

    for raw in ["file://example.invalid/tmp/sample.name", "file:relative.txt", "file:///tmp/one%00two",
                "file://name@localhost/tmp/one", "file://localhost:23/tmp/one", "file:///tmp/one%2Ftwo",
                "file:///tmp/one#section", "file:///tmp/one?part=2", "file:///tmp/%FF"] {
        let url = try #require(URL(string: raw))
        #expect(!url.isLocalFileReference)
        let capture = Capture.describe(Payload(items: [item(raw)]), source: .local)
        #expect(capture.clip.kind == .other)
        #expect(capture.payload.fileURLs.isEmpty)
    }

    try withHistory { history, board in
        let address = "file://example.invalid/tmp/report.txt"
        let payload = Payload(items: [local, item(address)])
        let copy = Capture.describe(payload, source: .local)
        #expect(copy.payload.fileURLs.isEmpty)
        #expect(!copy.clip.canUsePasteSpecial)
        // A stored group from an older app may already be labeled as files.
        var old = copy.clip
        old.kind = .file
        let id = try #require(history.add(Capture(clip: old, payload: payload)))
        #expect(throws: AppError.self) { try history.makeDraft([id]) }
        #expect(history.write([id], plain: false) != nil)
        #expect(board.pasteboardItems?.count == 2)
        #expect(board.pasteboardItems?.last?.string(forType: .fileURL) == address)
    }
}

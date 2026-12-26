import Foundation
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

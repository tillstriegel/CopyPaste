import AppKit
import Testing
@testable import CopyPaste

@Test func reviewOnlyLocalProjectsWithUnambiguousFilenames() throws {
    let file = URL(fileURLWithPath: "/tmp/Orders #3.COPYPASTEPROJECT")
    #expect(ProjectFile.canReview(file))
    for bad in ["https://example.org/Orders.copypasteproject", "file://elsewhere/tmp/Orders.copypasteproject",
                "file:///tmp/Orders.plist", "file:///tmp/Orders.copypasteproject?preview=1",
                "file:///tmp/Orders%0AHidden.copypasteproject", "file:///tmp/Orders%E2%80%AE.copypasteproject"] {
        let url = try #require(URL(string: bad))
        #expect(!ProjectFile.canReview(url))
    }
}

private func projectURL() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        .appendingPathExtension(ProjectFile.fileExtension)
}

@MainActor @Test func aProtectedExportRequiresThePasswordBeforeItCanBeImported() async throws {
    let url = projectURL()
    defer { try? FileManager.default.removeItem(at: url) }
    let password = UUID().uuidString + " café 🍃"
    try await withAsyncHistory { history in
        let project = Project(name: "Private project", color: 2)
        history.change { $0.projects = [project] }
        history.add(.text("Generated clipboard content"), to: project.id)
        let before = history.library
        try await ProjectFile.export(project.id, in: before, store: history.store, to: url, password: password)
        let bytes = try Data(contentsOf: url)
        for value in [project.name, "Generated clipboard content", password] {
            #expect(bytes.range(of: Data(value.utf8)) == nil)
        }
        for input in [nil, "Wrong password"] {
            do {
                _ = try await ProjectFile.read(from: url, password: input)
                Issue.record("Opened a protected project without the supplied password")
            } catch {
                let expected = input == nil ? ProjectProtection.passwordRequired : ProjectProtection.cannotUnlock
                #expect(error as? AppError == expected)
            }
        }
        let file = try await ProjectFile.read(from: url, password: password.decomposedStringWithCanonicalMapping)
        #expect(file.name == project.name && file.captures.map(\.clip.text) == ["Generated clipboard content"])
        #expect(history.library == before)
        try withHistory { destination, board in
            let queued = try #require(destination.add(.text("Keep this entry")))
            destination.stack.add([queued])
            let original = destination.library
            try #require(destination.copyWithoutSaving { file.captures })
            destination.poll()
            #expect(board.string(forType: .string) == "Generated clipboard content")
            #expect(board.types?.contains(.init("org.nspasteboard.TransientType")) == true)
            #expect(destination.stack.state == .paused && destination.stack.ids == [queued])
            #expect(destination.library == original)
            #expect(try destination.store.load() == original)
        }
        do {
            try await ProjectFile.export(project.id, in: before, store: history.store, to: url, password: "  ")
            Issue.record("Used a blank project password")
        } catch { #expect(error as? AppError == ProjectProtection.passwordRequired) }
        #expect(try Data(contentsOf: url) == bytes)
        try bytes.dropLast(10).write(to: url)
        do {
            _ = try await ProjectFile.read(from: url, password: password)
            Issue.record("Opened a truncated project")
        } catch { #expect(error as? AppError == ProjectProtection.cannotUnlock) }
    }
}

@MainActor @Test func projectFileTransfersOnlyTheChosenItemsInOrder() async throws {
    let url = projectURL()
    defer { try? FileManager.default.removeItem(at: url) }
    let rich = try Capture.editedText(NSAttributedString(string: "Hello 🌱"), rich: true)
    let paths = ["file:///tmp/first%20draft", "file:///tmp/second%20draft"]
    let files = Payload(items: paths.map { [Format(type: NSPasteboard.PasteboardType.fileURL.rawValue, data: Data($0.utf8))] })
    let source = Source(name: "Private Workspace", bundleID: "test.workspace")
    try await withAsyncHistory { history in
        let unrelated = try #require(history.add(.text("Unrelated content")))
        let document = try #require(history.add(.describe(files, source: source)))
        let greeting = try #require(history.add(.describe(rich.payload, source: source)))
        let project = Project(name: "Studio", color: 3, members: [document, greeting])
        let destination = Source(name: "Private Editor", bundleID: "test.editor")
        history.change { library in
            library.projects = [Project(name: "Elsewhere", color: 0, members: [unrelated]), project]
            library.clips[greeting]?.title = "Greeting"
            library.clips[greeting]?.recognizedText = "Local search data"
        }
        history.setOpeningProject(project.id, for: destination)
        history.markPasted([greeting])
        let before = history.library
        try await ProjectFile.export(project.id, in: before, store: history.store, to: url)
        #expect(history.library == before)
        let data = try Data(contentsOf: url)
        for value in [source.name, source.bundleID, destination.name, destination.bundleID, "openingApps",
                      "Local search data", "Elsewhere", "Unrelated content",
                      project.id.uuidString, greeting.uuidString, "lastPasted", "recognizedText"] {
            #expect(data.range(of: Data(value.utf8)) == nil)
        }
    }

    let file = try await ProjectFile.read(from: url)
    try await withAsyncHistory { history in
        let marker = try #require(history.add(.text("Current copy")))
        history.stack.start()
        history.stack.add([marker])
        let clipboard = history.board.changeCount
        let before = history.library
        try #require(history.importProject(file))
        let restored = try #require(history.library.projects.first)
        #expect(restored.color == 3 && restored.name == "Studio" && history.project == restored.id)
        #expect(restored.openingApps == nil)
        #expect(history.results.map(\.kind) == [.file, .rich])
        #expect(history.results.map(\.title) == ["", "Greeting"])
        #expect(history.results.allSatisfy { !$0.inHistory && $0.lastPasted == nil && $0.source == .local && $0.recognizedText.isEmpty })
        let expected = [files, rich.payload]
        #expect(try restored.members.map { try history.capture($0).payload } == expected)
        let after = history.library
        history.undo()
        #expect(try history.store.load() == before)
        history.redo()
        #expect(try history.store.load() == after)
        #expect(history.board.changeCount == clipboard && history.stack.entries.map(\.clipID) == [marker])
        let reopened = try History(store: history.store, board: history.board, defaults: history.defaults)
        #expect(reopened.results.map(\.id) == [marker])
        reopened.show(restored.id)
        #expect(try restored.members.map { try reopened.capture($0).payload } == expected)
        let id = try #require(restored.members.last)
        #expect(reopened.write([id], plain: false) != nil)
        #expect(reopened.board.string(forType: .string) == "Hello 🌱")
        reopened.show(nil)
        #expect(reopened.results.map(\.id) == [id, marker])
    }
}

@MainActor @Test func repeatedProjectImportsStayIndependentOfEarlierClips() async throws {
    let url = projectURL()
    defer { try? FileManager.default.removeItem(at: url) }
    try await withAsyncHistory { history in
        let first = try #require(history.add(.text("Note")))
        let second = try #require(history.add(.text("Another note")))
        let project = Project(name: "Ideas", color: 2, members: [first, second])
        history.change { library in
            library.projects = [project]
            library.clips[first]?.title = "One"
            library.clips[second]?.title = "Two"
        }
        #expect(history.replace(second, with: .text("Note")))
        history.markPasted([first])
        let before = history.library
        try await ProjectFile.export(project.id, in: before, store: history.store, to: url)
        let file = try await ProjectFile.read(from: url)
        for _ in 1...2 {
            #expect(history.importProject(file))
            #expect(history.results.map(\.title) == ["One", "Two"])
        }
        #expect(history.library.projects.map(\.name) == ["Ideas", "Ideas (2)", "Ideas (3)"])
        #expect(Set(history.library.projects.flatMap(\.members)).count == 6)
        let imported = try #require(history.cursor)
        #expect(history.saveNewItem(.text("Note")))
        #expect(history.cursor == imported && history.results.count == 2)
        #expect(history.replace(imported, with: .text("Edited copy")))
        #expect(history.library.clips[first] == before.clips[first])
        #expect(history.library.clips[second] == before.clips[second])
        history.show(nil)
        #expect(history.results.map(\.id) == [first, second])
        #expect(history.add(.text("Note")) == first)
        #expect(history.results.map(\.id) == [first, second])
    }
}

@MainActor @Test func aDuplicateNameAtTheTransferLimitCanBeExportedAgain() async throws {
    let url = projectURL()
    defer { try? FileManager.default.removeItem(at: url) }
    try await withAsyncHistory { history in
        let name = String(repeating: "🌻", count: 1024)
        let project = Project(name: name, color: 2)
        history.change { $0.projects = [project] }
        try await ProjectFile.export(project.id, in: history.library, store: history.store, to: url)
        let file = try await ProjectFile.read(from: url)
        for number in [2, 3] {
            #expect(history.importProject(file))
            let imported = try #require(history.library.projects.last)
            #expect(imported.name.hasSuffix(" (\(number))") && imported.name.utf8.count <= 4096)
            try await ProjectFile.export(imported.id, in: history.library, store: history.store, to: url)
            let exported = try await ProjectFile.read(from: url)
            #expect(exported.name == imported.name)
        }
        #expect(history.library.projects.first?.name == name)
    }
}

@MainActor @Test func failedExportsKeepThePreviousPrivateProjectFile() async throws {
    let url = projectURL()
    defer { try? FileManager.default.removeItem(at: url) }
    try await withAsyncHistory { history in
        let project = Project(name: "Samples", color: 0)
        history.change { $0.projects = [project] }
        try await ProjectFile.export(project.id, in: history.library, store: history.store, to: url)
        let empty = try await ProjectFile.read(from: url)
        #expect(empty.captures.isEmpty)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path)
        let saved = try #require(history.add(.text("Test"), to: project.id))
        try await ProjectFile.export(project.id, in: history.library, store: history.store, to: url)
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        #expect(attributes[.posixPermissions] as? Int == 0o600)
        let original = try Data(contentsOf: url)
        var damaged = history.library
        damaged.clips[saved]?.fingerprint = Data()
        do {
            try await ProjectFile.export(project.id, in: damaged, store: history.store, to: url)
            Issue.record("Exported an unreadable item")
        } catch { #expect(error as? AppError == .damagedItem) }
        #expect(try Data(contentsOf: url) == original)
    }
}

@Test func invalidProjectsAreRejectedBeforeAnyItemsReachTheLibrary() async throws {
    let url = projectURL()
    defer { try? FileManager.default.removeItem(at: url) }
    let ordinary = Capture.text("Hello").payload
    func item(_ payload: Payload) -> [String: Any] {
        ["title": "Label", "fingerprint": payload.fingerprint,
         "payload": ["items": payload.items.map { $0.map { ["type": $0.type, "data": $0.data] as [String: Any] } }]]
    }
    func write(_ second: [String: Any], name: String, version: Int) throws {
        let archive: [String: Any] = ["version": version, "name": name, "color": 0, "items": [item(ordinary), second]]
        let data = try PropertyListSerialization.data(fromPropertyList: archive, format: .binary, options: 0)
        try data.write(to: url)
    }
    func reject(_ invalid: [String: Any], name: String = "Sample", version: Int = 1) async throws {
        try write(invalid, name: name, version: version)
        do {
            _ = try await ProjectFile.read(from: url)
            Issue.record("Accepted a project with an invalid item or header")
        } catch {
            #expect(error is AppError)
            #expect(!error.localizedDescription.contains(url.path))
        }
    }
    try write(item(ordinary), name: "Sample", version: 1)
    let valid = try await ProjectFile.read(from: url)
    #expect(valid.captures.count == 2)
    var changed = item(ordinary)
    changed["fingerprint"] = Capture.text("Something else").clip.fingerprint
    try await reject(changed)
    try await reject(item(ordinary), version: 2)
    try await reject(item(ordinary), name: " \t ")
    try await reject(item(ordinary), name: "Samples\nImport anyway?")
    try await reject(item(Payload(items: [[]])))
    try await reject(item(Payload(items: [ordinary.items[0] + ordinary.items[0]])))
    for type in Capture.privateTypes.union([Capture.dragType, "org.nspasteboard.source"]) {
        let marked = Payload(items: ordinary.items + [[Format(type: type.uppercased(), data: Data())]])
        try await reject(item(marked))
    }
    try write(item(ordinary), name: "Renamed project", version: 1)
    let replacement = try await ProjectFile.read(from: url)
    #expect(replacement.name == "Renamed project")
    let handle = try FileHandle(forWritingTo: url)
    try handle.truncate(atOffset: UInt64(Capture.maximumBytes) + 1)
    try handle.close()
    do {
        _ = try await ProjectFile.read(from: url)
        Issue.record("Read an oversized file")
    } catch { #expect(error.localizedDescription.contains("64 MiB")) }
}

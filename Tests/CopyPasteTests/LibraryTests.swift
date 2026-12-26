import Testing
import Foundation
@testable import CopyPaste

func sample(_ text: String, age: Double = 0) -> Clip {
    Clip(date: Date(timeIntervalSince1970: 1000000 - age), source: .local,
         kind: .text, text: text, detail: "", fingerprint: Data(text.utf8))
}

@Test func historyAndProjects() {
    var library = Library()
    let a = library.record(sample("first", age: 100))
    let b = library.record(sample("second", age: 50))
    #expect(library.results(project: nil, filter: Filter()).map(\.id) == [b, a])
    let p = Project(name: "Work", color: 1)
    let q = Project(name: "Home", color: 2)
    library.projects = [p, q]
    library.pin([a, b, a], to: p.id)
    library.pin([a], to: q.id)
    library.pin([b], to: p.id, before: a)
    #expect(library.projects[0].members == [b, a])
    library.clips[a]?.title = "Label"
    #expect(library.record(sample("first")) == a)
    #expect(library.clips[a]?.title == "Label")
    #expect(library.results(project: nil, filter: Filter()).first?.id == a)
    library.expire(before: .distantFuture)
    #expect(library.results(project: nil, filter: Filter()).isEmpty)
    #expect(library.results(project: nil, filter: Filter(query: "LABEL first")).first?.id == a)
    library.removeProject(p.id)
    #expect(library.clips.count == 1)
    library.unpin([a], from: q.id)
    #expect(library.clips.isEmpty)
}

@Test func filtersAndLimits() {
    var library = Library()
    let a = library.record(sample("café Oslo"))
    for n in 1...10 { library.record(sample("item \(n)", age: Double(n))) }
    library.expire(before: .distantPast, limit: 3)
    #expect(library.clips.count == 3)
    let filter = Filter(query: "oslo cafe", kind: .text, source: "CopyPaste", days: 1)
    #expect(library.results(project: nil, filter: filter, now: Date(timeIntervalSince1970: 1000000)).first?.id == a)
    #expect(library.results(project: nil, filter: filter, now: Date(timeIntervalSince1970: 2000000)).isEmpty)
}

@Test func anOldPasteCannotDisplaceANewerCopyDuringCleanup() {
    var library = Library()
    let old = library.record(sample("Expired", age: 100))
    let recent = library.record(sample("Current"))
    let previous = library.record(sample("Previous", age: 1))
    library.markPasted([old], at: Date())
    library.expire(before: Date(timeIntervalSince1970: 999_990), limit: 2)
    #expect(library.results(project: nil, filter: Filter()).map(\.id) == [recent, previous])
}

@Test func persistenceAndRollback() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: url) }
    let store = try Store(directory: url)
    let payload = Payload(items: [[Format(type: "custom", data: Data([0, 1, 2]))]])
    var library = Library()
    let id = library.record(sample("one"))
    library.projects.append(Project(name: "Folder", color: 3, members: [id]))
    try store.save(from: Library(), to: library, payloads: [id: payload])
    #expect(try Store(directory: url).load() == library)
    #expect(try store.payload(id) == payload)
    var bad = Library()
    bad.record(sample("no payload"))
    #expect(throws: AppError.self) { try store.save(from: library, to: bad) }
    #expect(try store.load() == library)
    try store.save(from: library, to: Library())
    #expect(try store.load().clips.isEmpty)
    #expect(throws: AppError.self) { try store.payload(id) }
}

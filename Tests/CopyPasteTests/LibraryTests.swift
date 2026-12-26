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
    let filter = Filter(query: "oslo cafe", kind: .text, source: .local, period: .recent(1))
    #expect(library.results(project: nil, filter: filter, now: Date(timeIntervalSince1970: 1000000)).first?.id == a)
    #expect(library.results(project: nil, filter: filter, now: Date(timeIntervalSince1970: 2000000)).isEmpty)
}

@Test func dateFiltersIncludeWholeLocalDaysThroughClockChanges() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(identifier: "Europe/Berlin"))
    for (month, day, hours) in [(3, 29, 23), (10, 25, 25)] {
        let start = try #require(calendar.date(from: DateComponents(year: 2026, month: month, day: day)))
        let noon = start.addingTimeInterval(12 * 3600)
        let next = start.addingTimeInterval(Double(hours) * 3600)
        let period = try #require(CopyPeriod.including(noon, through: start, calendar: calendar))
        #expect(period == .dates(start..<next))
        #expect(CopyPeriod.including(next, through: start, calendar: calendar) == nil)
        var library = Library()
        for (index, date) in [start.addingTimeInterval(-1), start, next.addingTimeInterval(-0.1), next].enumerated() {
            var clip = sample("Copy \(index)")
            clip.date = date
            if index == 2 { clip.inHistory = false }
            library.clips[clip.id] = clip
        }
        let clips = library.inPasteOrder()
        let project = Project(name: "Book", color: 2, members: clips.reversed().map(\.id))
        library.projects = [project]
        library.markPasted([clips[3].id], at: noon)
        let filter = Filter(query: "copy", kind: .text, source: .local, period: period)
        #expect(library.results(project: nil, filter: Filter(period: period)).map(\.text) == ["Copy 2", "Copy 1"])
        #expect(library.results(project: project.id, filter: filter).map(\.text) == ["Copy 1", "Copy 2"])
        let both = try #require(CopyPeriod.including(start, through: next, calendar: calendar))
        #expect(library.results(project: nil, filter: Filter(period: both)).map(\.text) == ["Copy 3", "Copy 2", "Copy 1"])
    }
}

@Test func yesterdayStillWorksWhenTheLocalTimeDidNotExistYesterday() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(identifier: "America/Nuuk"))
    let day = DateComponents(year: 2024, month: 3, day: 31, hour: 23, minute: 30)
    let now = try #require(calendar.date(from: day))
    let today = calendar.startOfDay(for: now)
    let previous = try #require(calendar.date(from: DateComponents(year: 2024, month: 3, day: 30)))
    let choices = Filter().copyPeriods(at: now, calendar: calendar)
    let yesterday = try #require(choices.first { $0.1 == "Yesterday" }?.0)
    #expect(yesterday == .dates(previous..<today))
    #expect(CopyPeriod.including(previous, through: previous, calendar: calendar) == yesterday)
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

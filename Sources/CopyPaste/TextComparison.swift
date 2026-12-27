import Foundation

// Ranges refer to the unchanged plain text in each pane. A zero-length
// range marks the corresponding position for an insertion or a deletion.
struct TextComparison {
    struct Change: Equatable {
        let first: NSRange
        let second: NSRange
    }

    private(set) var changes: [Change] = []
    private(set) var grouped = false

    init(_ first: String, _ second: String) async throws {
        try Task.checkCancellation()
        guard first.utf8.count + second.utf8.count <= 512 * 1_024 else {
            throw AppError("Choose two items with up to 512 KiB of plain text in total.")
        }
        guard !first.utf8.elementsEqual(second.utf8) else { return }
        let left = try Words(first)
        let right = try Words(second)
        // Keep differences in accents and Unicode representation visible.
        func same(_ a: Substring, _ b: Substring) -> Bool { a.utf8.elementsEqual(b.utf8) }
        var start = 0
        var endA = left.parts.count, endB = right.parts.count
        while start < min(endA, endB), same(left.parts[start], right.parts[start]) { start += 1 }
        while endA > start, endB > start, same(left.parts[endA - 1], right.parts[endB - 1]) {
            endA -= 1
            endB -= 1
        }
        try Task.checkCancellation()
        // The cost of diffing unrelated passages can grow quadratically.
        // Show the whole changed passage when it is too large to subdivide.
        guard (endA - start) + (endB - start) <= 2_000 else {
            grouped = true
            changes = [Change(first: left.range(start, endA), second: right.range(start, endB))]
            return
        }
        let difference = right.parts[start..<endB].difference(from: left.parts[start..<endA], by: same)
        var removed = Set<Int>(), inserted = Set<Int>()
        for change in difference {
            switch change {
            case .remove(let offset, _, _): removed.insert(start + offset)
            case .insert(let offset, _, _): inserted.insert(start + offset)
            }
        }
        var a = start, b = start
        while a < endA || b < endB {
            let fromA = a, fromB = b
            while removed.contains(a) { a += 1 }
            while inserted.contains(b) { b += 1 }
            if a != fromA || b != fromB {
                changes.append(Change(first: left.range(fromA, a), second: right.range(fromB, b)))
            } else {
                a += 1
                b += 1
            }
        }
    }

    // Split at whole characters so an accent, emoji or CRLF stays intact.
    // Track UTF-16 offsets once for AppKit, even on long non-ASCII lines.
    private struct Words {
        var parts: [Substring] = []
        var offsets = [0]

        init(_ text: String) throws {
            var start = text.startIndex
            var offset = 0
            while start < text.endIndex {
                if parts.count.isMultiple(of: 512) { try Task.checkCancellation() }
                var end = text.index(after: start)
                if text[start].isLetter || text[start].isNumber {
                    while end < text.endIndex, text[end].isLetter || text[end].isNumber {
                        text.formIndex(after: &end)
                    }
                }
                let part = text[start..<end]
                parts.append(part)
                offset += part.utf16.count
                offsets.append(offset)
                start = end
            }
        }

        func range(_ start: Int, _ end: Int) -> NSRange {
            NSRange(location: offsets[start], length: offsets[end] - offsets[start])
        }
    }
}

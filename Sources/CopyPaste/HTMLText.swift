import Foundation

// Read HTML without a web view, scripts or external entities.
struct HTMLText {
    private var text = ""

    static func read(_ markup: String) -> String? {
        guard let document = try? XMLDocument(xmlString: markup, options: [
            .documentTidyHTML, .nodeLoadExternalEntitiesNever, .nodePreserveWhitespace
        ]), let body = document.rootElement()?.elements(forName: "body").first else { return nil }

        var result = HTMLText()
        guard result.append(body), result.text.unicodeScalars.contains(where: { !$0.properties.isWhitespace })
        else { return nil }
        // Keep leading indentation in code and empty columns at either edge of a table.
        return result.text.trimmingCharacters(in: .newlines)
    }

    private mutating func lineBreak() {
        if !text.isEmpty && !text.hasSuffix("\n") { text += "\n" }
    }

    private mutating func append(_ node: XMLNode, depth: Int = 0, inCell: Bool = false) -> Bool {
        // For deeply nested markup, keep the original instead of returning partial text.
        guard depth < 128 else { return false }
        if node.kind == .text {
            if let value = node.stringValue { text += value }
            return true
        }
        guard let tag = node as? XMLElement, tag.attribute(forName: "hidden") == nil,
              let name = tag.name, !["script", "style", "noscript", "template"].contains(name)
        else { return true }

        // Only quote the outer cells. Nested tables stay inside their parent cell.
        if name == "tr" && !inCell { return appendRow(tag, depth: depth) }

        // Tidy adds breaks to paragraphs and <br>, but runs list items together.
        let block = ["li", "dt", "dd", "pre", "table"].contains(name)
        if block { lineBreak() }
        for child in tag.children ?? [] {
            if name == "table" && child.kind == .text { continue }
            guard append(child, depth: depth + 1, inCell: inCell) else { return false }
        }
        if block { lineBreak() }
        return true
    }

    private mutating func appendRow(_ row: XMLElement, depth: Int) -> Bool {
        var fields: [String] = []
        for case let cell as XMLElement in row.children ?? [] {
            guard cell.name == "td" || cell.name == "th", cell.attribute(forName: "hidden") == nil else { continue }
            var field = HTMLText()
            guard field.append(cell, depth: depth + 1, inCell: true) else { return false }
            fields.append(field.quotedCell)
        }
        if !fields.isEmpty {
            lineBreak()
            text += fields.joined(separator: "\t") + "\n"
        }
        return true
    }

    private static let delimiters = CharacterSet.newlines.union(CharacterSet(charactersIn: "\t\""))

    private var quotedCell: String {
        // Tidy pads table cells with a trailing space.
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.rangeOfCharacter(from: Self.delimiters) != nil else { return value }
        return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}

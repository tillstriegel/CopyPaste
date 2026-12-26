import SwiftUI

struct HexColor {
    let red: Int
    let green: Int
    let blue: Int

    init?(_ text: String) {
        guard text.utf8.count == 7, text.first == "#", text.dropFirst().allSatisfy(\.isHexDigit),
              let value = Int(text.dropFirst(), radix: 16) else { return nil }
        red = value >> 16
        green = (value >> 8) & 255
        blue = value & 255
    }

    var swatch: Color { Color(red: Double(red) / 255, green: Double(green) / 255, blue: Double(blue) / 255) }
    var rgb: String { "rgb(\(red), \(green), \(blue))" }
}

extension Clip {
    var color: HexColor? { kind == .color ? HexColor(text) : nil }

    // Menus need only literal markers. A character search on a large clip can
    // block the shelf. Use explicit byte lengths so embedded NULs are safe.
    func hasTextMarker(_ marker: StaticString) -> Bool {
        var source = text
        return source.withUTF8 { bytes in
            marker.withUTF8Buffer { token in
                guard let first = token.first, !bytes.isEmpty,
                      memchr(bytes.baseAddress, Int32(first), bytes.count) != nil else { return false }
                return token.count == 1 || memmem(bytes.baseAddress, bytes.count, token.baseAddress, token.count) != nil
            }
        }
    }

    var cleanLink: String? { LinkParts(self)?.cleanLink }
}

struct LinkParts {
    struct Parameter {
        let name: String
        let value: String?
        let tracking: Bool
    }

    let host: String
    let port: Int?
    let path: String
    let fragment: String?
    let parameters: [Parameter]
    let cleanLink: String?

    init?(_ clip: Clip) {
        guard clip.kind == .link, let url = Capture.webURL(clip.text), let host = url.host, !host.isEmpty else { return nil }
        self.host = host
        port = url.port
        path = url.path(percentEncoded: true)

        // Read the original query. Rebuilding it with URLComponents can change
        // escapes, repeated keys and the distinction between a flag and an empty value.
        let link = clip.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let end = link.firstIndex(of: "#") ?? link.endIndex
        fragment = end == link.endIndex ? nil : String(link[link.index(after: end)...])
        guard let start = link[..<end].firstIndex(of: "?") else {
            parameters = []
            cleanLink = nil
            return
        }
        let parts = link[link.index(after: start)..<end].split(separator: "&", omittingEmptySubsequences: false)
        var kept: [Substring] = []
        var rows: [Parameter] = []
        for parameter in parts {
            let key = String(parameter.prefix { $0 != "=" })
            let name = (key.removingPercentEncoding ?? key).lowercased()
            let tracking = Self.trackingParameters.contains(name)
            if !tracking { kept.append(parameter) }
            if parameter.isEmpty { continue }
            let value = parameter.firstIndex(of: "=").map { String(parameter[parameter.index(after: $0)...]) }
            rows.append(Parameter(name: key, value: value, tracking: tracking))
        }
        parameters = rows
        if kept.count == parts.count {
            cleanLink = nil
        } else {
            let query = kept.isEmpty ? "" : "?" + kept.joined(separator: "&")
            cleanLink = String(link[..<start]) + query + link[end...]
        }
    }

    private static let trackingParameters: Set<String> = [
        "utm_source", "utm_medium", "utm_campaign", "utm_term", "utm_content", "utm_id",
        "utm_source_platform", "utm_creative_format", "utm_marketing_tactic",
        "fbclid", "gclid", "dclid", "msclkid", "mc_cid", "mc_eid"
    ]
}

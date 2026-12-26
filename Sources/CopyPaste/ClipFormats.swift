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

    // Work on the original query so unrelated escapes, repeated keys and fragments stay intact.
    var cleanLink: String? {
        guard kind == .link else { return nil }
        let link = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let end = link.firstIndex(of: "#") ?? link.endIndex
        guard let start = link[..<end].firstIndex(of: "?") else { return nil }
        let parameters = link[link.index(after: start)..<end].split(separator: "&", omittingEmptySubsequences: false)
        let kept = parameters.filter { parameter in
            let key = String(parameter.prefix { $0 != "=" })
            let name = (key.removingPercentEncoding ?? key).lowercased()
            return !Self.trackingParameters.contains(name)
        }
        guard kept.count != parameters.count else { return nil }
        let query = kept.isEmpty ? "" : "?" + kept.joined(separator: "&")
        return String(link[..<start]) + query + link[end...]
    }

    private static let trackingParameters: Set<String> = [
        "utm_source", "utm_medium", "utm_campaign", "utm_term", "utm_content", "utm_id",
        "utm_source_platform", "utm_creative_format", "utm_marketing_tactic",
        "fbclid", "gclid", "dclid", "msclkid", "mc_cid", "mc_eid"
    ]
}

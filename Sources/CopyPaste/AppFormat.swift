import SwiftUI

enum PasteFormat: String, Codable {
    case automatic, original, plain
}

struct AppFormat: Codable {
    let app: Source
    let format: PasteFormat

    func matches(_ destination: Source) -> Bool {
        app.bundleID.caseInsensitiveCompare(destination.bundleID) == .orderedSame
    }
}

extension History {
    func usesPlainText(in destination: Source) -> Bool {
        guard !appFormats.isEmpty, canSetDefaults(for: destination),
              let rule = appFormats.first(where: { $0.matches(destination) }) else { return plainByDefault }
        return rule.format == .plain
    }

    func setPasteFormat(_ format: PasteFormat, for destination: Source) {
        guard !sessionInactive, format == .automatic || canSetDefaults(for: destination) else { return }
        var rules = appFormats.filter { !$0.matches(destination) }
        if format != .automatic { rules.append(AppFormat(app: destination, format: format)) }
        appFormats = rules
    }
}

struct AppFormatMenu: View {
    let title: String
    let destination: Source
    @ObservedObject var history: History

    var body: some View {
        Menu(title) {
            if history.canSetDefaults(for: destination) {
                Picker("Text format", selection: Binding(
                    get: { history.appFormats.first { $0.matches(destination) }?.format ?? .automatic },
                    set: { history.setPasteFormat($0, for: destination) }
                )) {
                    Text(history.plainByDefault ? "Use Default (Plain Text)" : "Use Default (Keep Formatting)")
                        .tag(PasteFormat.automatic)
                    Text("Keep Formatting").tag(PasteFormat.original)
                    Text("Plain Text").tag(PasteFormat.plain)
                }
                .labelsHidden().pickerStyle(.inline)
            } else {
                Button("Remove Setting") { history.setPasteFormat(.automatic, for: destination) }
            }
        }
    }
}

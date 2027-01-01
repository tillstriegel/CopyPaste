import AppKit
import Carbon
// The SDK declares this fixed option key as a mutable C global.
@preconcurrency import var ApplicationServices.kAXTrustedCheckOptionPrompt

extension History {
    var shortcutWarning: String? {
        guard !unavailableShortcuts.isEmpty else { return nil }
        let keys = unavailableShortcuts.map { bindings[$0].label }.joined(separator: " or ")
        return "Can’t use \(keys). CopyPaste will retry."
    }

    var shelfShortcut: KeyChord? {
        unavailableShortcuts.contains(.panel) ? nil : bindings.active(.panel)
    }

    var addToStackTitle: String {
        let title = "Add to Stack"
        return unavailableShortcuts.contains(.stack) ? title : bindings.title(title, for: .stack)
    }

    var suggestedShelfShortcut: KeyChord? {
        guard unavailableShortcuts.contains(.panel) else { return nil }
        // Check CopyPaste's own bindings here. Ask macOS to register a
        // replacement only when the user chooses it.
        return [KeyChord.alternate, .panel].first {
            !bindings.panel.matches($0) && bindings.setting(.panel, to: $0) != nil
        }
    }
}

enum Shortcut: UInt32, CaseIterable, Codable {
    case panel = 1, stack, next, all, pause
    case toggleList = 101, findProject, pin, newProject, newText, edit, rename, open, reveal, pauseOnShelf, itemActions, moveToProject

    var isShelf: Bool {
        switch self {
        case .panel, .stack, .next, .all, .pause: false
        default: true
        }
    }

    static let shelfCommands = allCases.filter { key in
        if #available(macOS 14.4, *) { return key.isShelf }
        return key.isShelf && key != .itemActions
    }

    var title: String {
        switch self {
        case .panel: "Show CopyPaste"
        case .stack: "Start or add to stack"
        case .next: "Paste next item"
        case .all: "Paste entire stack"
        case .pause: "Pause or resume history"
        case .toggleList: "Switch between cards and list"
        case .findProject: "Find a project"
        case .pin: "Pin to a project"
        case .moveToProject: "Move to a project"
        case .newProject: "New project"
        case .newText: "New text"
        case .edit: "Edit text or image"
        case .rename: "Rename an item"
        case .open: "Open link or show in Finder"
        case .reveal: "Reveal in history or project"
        case .pauseOnShelf: "Pause or resume history"
        case .itemActions: "Show item actions"
        }
    }

    var standard: KeyChord {
        switch self {
        case .panel: .panel
        case .stack: .stack
        case .next: .pasteNext
        case .all: .pasteAll
        case .pause: .pause
        case .toggleList: KeyChord(key: kVK_ANSI_L, modifiers: cmdKey, character: "L")
        case .findProject: KeyChord(key: kVK_ANSI_P, modifiers: cmdKey, character: "P")
        case .pin: KeyChord(key: kVK_ANSI_D, modifiers: cmdKey, character: "D")
        case .moveToProject: KeyChord(key: kVK_ANSI_D, modifiers: shiftKey | cmdKey, character: "D")
        case .newProject: KeyChord(key: kVK_ANSI_N, modifiers: shiftKey | cmdKey, character: "N")
        case .newText: KeyChord(key: kVK_ANSI_N, modifiers: cmdKey, character: "N")
        case .edit: KeyChord(key: kVK_ANSI_E, modifiers: cmdKey, character: "E")
        case .rename: KeyChord(key: kVK_ANSI_R, modifiers: cmdKey, character: "R")
        case .open: KeyChord(key: kVK_ANSI_O, modifiers: cmdKey, character: "O")
        case .reveal: KeyChord(key: kVK_ANSI_G, modifiers: cmdKey, character: "G")
        case .pauseOnShelf: KeyChord(key: kVK_ANSI_T, modifiers: cmdKey, character: "T")
        case .itemActions: KeyChord(key: kVK_ANSI_K, modifiers: cmdKey, character: "K")
        }
    }

    var requiresStack: Bool { self == .next || self == .all }
}

struct KeyChord: Codable, Equatable {
    let key: Int
    let modifiers: Int
    let character: String

    static let panel = KeyChord(key: kVK_ANSI_V, modifiers: cmdKey | shiftKey, character: "V")
    static let alternate = KeyChord(key: kVK_ANSI_V, modifiers: cmdKey | optionKey, character: "V")
    static let stack = KeyChord(key: kVK_ANSI_C, modifiers: cmdKey | shiftKey, character: "C")
    static let pasteNext = KeyChord(key: kVK_ANSI_V, modifiers: cmdKey, character: "V")
    static let pasteAll = KeyChord(key: kVK_ANSI_V, modifiers: cmdKey | optionKey | controlKey, character: "V")
    static let pause = KeyChord(key: kVK_ANSI_P, modifiers: controlKey | shiftKey, character: "P")

    var label: String {
        var result = ""
        if modifiers & controlKey != 0 { result += "⌃" }
        if modifiers & optionKey != 0 { result += "⌥" }
        if modifiers & shiftKey != 0 { result += "⇧" }
        if modifiers & cmdKey != 0 { result += "⌘" }
        return result + character.uppercased()
    }

    func isValid(for shortcut: Shortcut?) -> Bool {
        guard (0...127).contains(key), character.count == 1, let first = character.first,
              first.isLetter || first.isNumber else { return false }
        if shortcut?.isShelf == true && modifiers == cmdKey { return true }
        let allowed = cmdKey | optionKey | shiftKey | controlKey
        return modifiers & ~allowed == 0 && modifiers.nonzeroBitCount >= 2 && modifiers & (cmdKey | controlKey) != 0
    }

    func matches(_ other: KeyChord) -> Bool {
        key == other.key && modifiers == other.modifiers
    }

    func reservedByShelf(for shortcut: Shortcut) -> Bool {
        if modifiers == cmdKey {
            return ["a", "c", "f", "h", "m", "q", "s", "v", "w", "x", "z"].contains(character.lowercased()) ||
                character.first?.isNumber == true ||
                Self.quickPasteKeys.contains(key) || key == kVK_ANSI_0
        }
        guard modifiers == cmdKey | shiftKey else { return false }
        if Self.quickPasteKeys.contains(key) { return true }
        return shortcut.isShelf ? character.lowercased() == "z" : key == kVK_ANSI_Z
    }

    var isFindPrevious: Bool {
        modifiers == cmdKey | shiftKey && character.lowercased() == "g"
    }

    var isFillFields: Bool {
        modifiers == cmdKey | shiftKey && character.lowercased() == "f"
    }

    static let quickPasteKeys = [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5,
                                 kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9]

    static func modifiers(for event: NSEvent) -> Int {
        var modifiers = 0
        if event.modifierFlags.contains(.control) { modifiers |= controlKey }
        if event.modifierFlags.contains(.option) { modifiers |= optionKey }
        if event.modifierFlags.contains(.shift) { modifiers |= shiftKey }
        if event.modifierFlags.contains(.command) { modifiers |= cmdKey }
        return modifiers
    }

    static func recorded(from event: NSEvent, for shortcut: Shortcut? = nil) -> KeyChord? {
        guard !event.modifierFlags.contains(.function),
              let character = event.characters(byApplyingModifiers: []) else { return nil }
        let chord = KeyChord(key: Int(event.keyCode), modifiers: modifiers(for: event), character: character)
        if shortcut == .next && chord.matches(.pasteNext) { return .pasteNext }
        return chord.isValid(for: shortcut) ? chord : nil
    }
}

struct KeyBindings: Codable, Equatable {
    var panel: KeyChord = .panel
    var stack: KeyChord = .stack
    var next: KeyChord = .pasteNext
    var all: KeyChord = .pasteAll
    var pause: KeyChord = .pause
    var disabled: Set<Shortcut> = [.pause]
    var shelf: [Shortcut: KeyChord] = [:]

    subscript(_ shortcut: Shortcut) -> KeyChord {
        get {
            switch shortcut {
            case .panel: panel
            case .stack: stack
            case .next: next
            case .all: all
            case .pause: pause
            default: shelf[shortcut] ?? shortcut.standard
            }
        }
        set {
            switch shortcut {
            case .panel: panel = newValue
            case .stack: stack = newValue
            case .next: next = newValue
            case .all: all = newValue
            case .pause: pause = newValue
            default: shelf[shortcut] = newValue == shortcut.standard ? nil : newValue
            }
        }
    }

    func active(_ key: Shortcut) -> KeyChord? { disabled.contains(key) ? nil : self[key] }

    // Keep an existing assignment on the shelf. Stack paste keys are inactive there.
    var canFillFieldsFromShelf: Bool {
        !Shortcut.allCases.contains { !$0.requiresStack && active($0)?.isFillFields == true }
    }

    var fillFieldsTitle: String {
        canFillFieldsFromShelf ? "Fill In Fields…   ⇧⌘F" : "Fill In Fields…"
    }

    func title(_ text: String, for key: Shortcut) -> String {
        guard let chord = active(key) else { return text }
        return text + "   " + chord.label
    }

    // Shelf commands follow the typed letter, like a menu key equivalent.
    // Carbon shortcuts use physical keys and are checked separately.
    func shelfCommand(for event: NSEvent) -> Shortcut? {
        let flags = KeyChord.modifiers(for: event)
        guard flags & (cmdKey | controlKey) != 0, !event.modifierFlags.contains(.function),
              let typed = event.charactersIgnoringModifiers, !typed.isEmpty else { return nil }
        // Shift can turn a recorded digit into punctuation.
        let letter = (typed.first?.isLetter == true ? typed : event.characters(byApplyingModifiers: []) ?? typed).lowercased()
        return Shortcut.shelfCommands.first { key in
            guard let chord = active(key), chord.modifiers == flags else { return false }
            return chord.character.lowercased() == letter
        }
    }

    private func conflicts(_ first: Shortcut, with second: Shortcut) -> Bool {
        let lhs = self[first], rhs = self[second]
        guard lhs.modifiers == rhs.modifiers else { return false }
        if !first.isShelf || !second.isShelf, lhs.key == rhs.key { return true }
        return (first.isShelf || second.isShelf) && lhs.character.lowercased() == rhs.character.lowercased()
    }

    var isValid: Bool {
        guard shelf.keys.allSatisfy(\.isShelf) else { return false }
        var used: [Shortcut] = []
        for key in Shortcut.allCases {
            let chord = self[key]
            if !(key == .next && chord == .pasteNext) {
                guard chord.isValid(for: key), !chord.reservedByShelf(for: key) else { return false }
            }
            if disabled.contains(key) { continue }
            if used.contains(where: { conflicts(key, with: $0) }) { return false }
            used.append(key)
        }
        return true
    }

    func setting(_ key: Shortcut, to chord: KeyChord?) -> KeyBindings? {
        var updated = self
        if let chord {
            // Existing global shortcuts can predate draft commands. Keep them on load,
            // but don't record new conflicts. Stack paste keys are off in the editor.
            if !key.isShelf && !key.requiresStack && (chord.isFindPrevious || chord.isFillFields) { return nil }
            if chord.modifiers == cmdKey | shiftKey, chord.character.lowercased() == "z" { return nil }
            updated[key] = chord
            updated.disabled.remove(key)
        } else {
            updated.disabled.insert(key)
        }
        return updated.isValid ? updated : nil
    }

    static func load(from defaults: UserDefaults) -> KeyBindings {
        if let data = defaults.data(forKey: "keyBindings"),
           let saved = try? PropertyListDecoder().decode(Self.self, from: data), saved.isValid { return saved }
        return KeyBindings(panel: defaults.bool(forKey: "alternate") ? .alternate : .panel)
    }

    func save(to defaults: UserDefaults) {
        defaults.set(try? PropertyListEncoder().encode(self), forKey: "keyBindings")
    }
}

extension KeyBindings {
    // Older versions saved only the two global shortcuts.
    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        panel = try fields.decode(KeyChord.self, forKey: .panel)
        stack = try fields.decode(KeyChord.self, forKey: .stack)
        next = try fields.decodeIfPresent(KeyChord.self, forKey: .next) ?? .pasteNext
        all = try fields.decodeIfPresent(KeyChord.self, forKey: .all) ?? .pasteAll
        pause = try fields.decodeIfPresent(KeyChord.self, forKey: .pause) ?? .pause
        disabled = try fields.decodeIfPresent(Set<Shortcut>.self, forKey: .disabled) ?? [.pause]
        if let saved = try fields.decodeIfPresent([Shortcut: KeyChord].self, forKey: .shelf) {
            shelf = saved
            // Earlier versions let users assign this key to another command.
            if saved[.moveToProject] == nil, Shortcut.allCases.contains(where: {
                $0 != .moveToProject && !disabled.contains($0) && conflicts(.moveToProject, with: $0)
            }) {
                disabled.insert(.moveToProject)
            }
        } else {
            // A saved global key can type a different letter on another layout.
            // Keep it when migrating and disable only the conflicting new default.
            let existing = Shortcut.allCases.filter { !$0.isShelf && !disabled.contains($0) }
            for key in Shortcut.shelfCommands where existing.contains(where: { conflicts(key, with: $0) }) {
                disabled.insert(key)
            }
        }
    }
}

final class Shortcuts {
    private var refs: [Shortcut: (key: Int, modifiers: Int, ref: EventHotKeyRef)] = [:]
    private var handler: EventHandlerRef?
    var action: ((Shortcut) -> Void)?

    init() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            var key = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                           EventParamType(typeEventHotKeyID), nil,
                                           MemoryLayout<EventHotKeyID>.size, nil, &key)
            guard status == noErr, key.signature == 0x43505950, let shortcut = Shortcut(rawValue: key.id)
            else { return OSStatus(eventNotHandledErr) }
            Unmanaged<Shortcuts>.fromOpaque(context).takeUnretainedValue().action?(shortcut)
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }

    func register(_ shortcut: Shortcut, _ chord: KeyChord) -> Bool {
        register(shortcut, key: chord.key, modifiers: chord.modifiers)
    }

    func register(_ shortcut: Shortcut, key: Int, modifiers: Int) -> Bool {
        guard handler != nil, !shortcut.isShelf else { return false }
        if let old = refs[shortcut], old.key == key, old.modifiers == modifiers { return true }
        // Keep the working shortcut until macOS accepts its replacement.
        let id = EventHotKeyID(signature: 0x43505950, id: shortcut.rawValue)
        var ref: EventHotKeyRef?
        let result = RegisterEventHotKey(UInt32(key), UInt32(modifiers), id, GetApplicationEventTarget(), OptionBits(kEventHotKeyExclusive), &ref)
        guard result == noErr, let ref else { return false }
        remove(shortcut)
        refs[shortcut] = (key, modifiers, ref)
        return true
    }

    func remove(_ shortcut: Shortcut) {
        if let old = refs.removeValue(forKey: shortcut) { UnregisterEventHotKey(old.ref) }
    }

    deinit {
        for binding in refs.values { UnregisterEventHotKey(binding.ref) }
        if let handler { RemoveEventHandler(handler) }
    }
}

enum DirectPaste {
    static var enabled: Bool { AXIsProcessTrusted() }

    @MainActor static func request() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
        _ = AXIsProcessTrustedWithOptions(options as CFDictionary)
    }

    static func send(to target: NSRunningApplication?, key: Int = kVK_ANSI_V) -> Bool {
        guard enabled, let target, !target.isTerminated,
              target.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              NSWorkspace.shared.frontmostApplication == target,
              let source = CGEventSource(stateID: .privateState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(key), keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(key), keyDown: false)
        else { return false }
        down.flags = .maskCommand
        up.flags = .maskCommand
        down.postToPid(target.processIdentifier)
        up.postToPid(target.processIdentifier)
        return true
    }
}

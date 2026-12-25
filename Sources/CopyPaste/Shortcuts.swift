import AppKit
import Carbon

enum Shortcut: UInt32 {
    case panel = 1, stack, next, all
}

struct KeyChord: Codable, Equatable {
    let key: Int
    let modifiers: Int
    let character: String

    static let panel = KeyChord(key: kVK_ANSI_V, modifiers: cmdKey | shiftKey, character: "V")
    static let alternate = KeyChord(key: kVK_ANSI_V, modifiers: cmdKey | optionKey, character: "V")
    static let stack = KeyChord(key: kVK_ANSI_C, modifiers: cmdKey | shiftKey, character: "C")
    static let pasteAll = KeyChord(key: kVK_ANSI_V, modifiers: cmdKey | optionKey | controlKey, character: "V")

    var label: String {
        var result = ""
        if modifiers & controlKey != 0 { result += "⌃" }
        if modifiers & optionKey != 0 { result += "⌥" }
        if modifiers & shiftKey != 0 { result += "⇧" }
        if modifiers & cmdKey != 0 { result += "⌘" }
        return result + character.uppercased()
    }

    var isValid: Bool {
        guard (0...127).contains(key), character.count == 1, let first = character.first,
              first.isLetter || first.isNumber else { return false }
        let allowed = cmdKey | optionKey | shiftKey | controlKey
        return modifiers & ~allowed == 0 && modifiers.nonzeroBitCount >= 2 && modifiers & (cmdKey | controlKey) != 0
    }

    func matches(_ other: KeyChord) -> Bool {
        key == other.key && modifiers == other.modifiers
    }

    var reservedByShelf: Bool {
        if matches(.pasteAll) { return true }
        guard modifiers == cmdKey | shiftKey else { return false }
        return key == kVK_ANSI_N || key == kVK_ANSI_Z || Self.quickPasteKeys.contains(key)
    }

    static let quickPasteKeys = [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5,
                                 kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9]

    static func recorded(from event: NSEvent) -> KeyChord? {
        guard let character = event.characters(byApplyingModifiers: []) else { return nil }
        var modifiers = 0
        if event.modifierFlags.contains(.control) { modifiers |= controlKey }
        if event.modifierFlags.contains(.option) { modifiers |= optionKey }
        if event.modifierFlags.contains(.shift) { modifiers |= shiftKey }
        if event.modifierFlags.contains(.command) { modifiers |= cmdKey }
        let chord = KeyChord(key: Int(event.keyCode), modifiers: modifiers, character: character)
        return chord.isValid ? chord : nil
    }
}

struct KeyBindings: Codable, Equatable {
    var panel: KeyChord = .panel
    var stack: KeyChord = .stack

    static func load(from defaults: UserDefaults) -> KeyBindings {
        if let data = defaults.data(forKey: "keyBindings"),
           let saved = try? PropertyListDecoder().decode(Self.self, from: data),
           saved.panel.isValid, saved.stack.isValid, !saved.panel.matches(saved.stack),
           !saved.panel.reservedByShelf, !saved.stack.reservedByShelf { return saved }
        return KeyBindings(panel: defaults.bool(forKey: "alternate") ? .alternate : .panel)
    }

    func save(to defaults: UserDefaults) {
        defaults.set(try? PropertyListEncoder().encode(self), forKey: "keyBindings")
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
        guard handler != nil else { return false }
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

    static func request() {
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

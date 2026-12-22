import AppKit
import Carbon

enum Shortcut: UInt32 {
    case panel = 1, stack, next, all
}

final class Shortcuts {
    private var refs: [Shortcut: EventHotKeyRef] = [:]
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

    func register(_ shortcut: Shortcut, key: Int, modifiers: Int) -> Bool {
        if refs[shortcut] != nil { return true }
        let id = EventHotKeyID(signature: 0x43505950, id: shortcut.rawValue)
        var ref: EventHotKeyRef?
        let result = RegisterEventHotKey(UInt32(key), UInt32(modifiers), id, GetApplicationEventTarget(), OptionBits(kEventHotKeyExclusive), &ref)
        refs[shortcut] = ref
        return result == noErr && ref != nil && handler != nil
    }

    func remove(_ shortcut: Shortcut) {
        if let ref = refs.removeValue(forKey: shortcut) { UnregisterEventHotKey(ref) }
    }

    deinit {
        for ref in refs.values { UnregisterEventHotKey(ref) }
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

import AppKit
import Carbon
import Testing
@testable import CopyPaste

@Test func shortcutsKeepExistingPreferencesAndRejectDamagedSettings() throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    #expect(KeyBindings.load(from: defaults) == KeyBindings())
    defaults.set(true, forKey: "alternate")
    #expect(KeyBindings.load(from: defaults).panel == .alternate)
    let custom = KeyChord(key: kVK_ANSI_K, modifiers: controlKey | shiftKey, character: "k")
    let bindings = KeyBindings(panel: .panel, stack: custom)
    bindings.save(to: defaults)
    #expect(KeyBindings.load(from: defaults) == bindings)
    #expect(custom.label == "⌃⇧K")
    let quick = KeyChord(key: kVK_ANSI_1, modifiers: cmdKey | shiftKey, character: "1")
    for bad in [KeyChord.pasteAll, .stack, quick, KeyChord(key: -1, modifiers: cmdKey, character: "V")] {
        KeyBindings(panel: bad).save(to: defaults)
        #expect(KeyBindings.load(from: defaults).panel == .alternate)
    }
}

@MainActor @Test func shortcutRecorderRequiresDeliberateKeyCombinations() throws {
    func event(_ flags: NSEvent.ModifierFlags) throws -> NSEvent {
        try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                                     windowNumber: 0, context: nil, characters: "k", charactersIgnoringModifiers: "k",
                                     isARepeat: false, keyCode: UInt16(kVK_ANSI_K)))
    }
    #expect(try KeyChord.recorded(from: event([])) == nil)
    #expect(try KeyChord.recorded(from: event(.command)) == nil)
    #expect(try KeyChord.recorded(from: event([.option, .shift])) == nil)
    let chord = try #require(try KeyChord.recorded(from: event([.command, .control, .option])))
    #expect(chord.key == kVK_ANSI_K)
    #expect(chord.modifiers == cmdKey | controlKey | optionKey)
    #expect(!chord.matches(.pasteAll))
}

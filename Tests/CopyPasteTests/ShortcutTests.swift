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

@Test func shortcutsLoadLegacyKeysWithoutTakingANewGlobalShortcut() throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let custom = KeyChord(key: kVK_ANSI_J, modifiers: cmdKey | optionKey, character: "j")
    let data = try PropertyListEncoder().encode(["panel": KeyChord.alternate, "stack": custom])
    defaults.set(data, forKey: "keyBindings")
    let saved = KeyBindings.load(from: defaults)
    #expect(saved.panel == .alternate && saved.stack == custom)
    #expect(saved.active(.next) == .pasteNext && saved.active(.all) == .pasteAll)
    #expect(saved.active(.pause) == nil)
    let off = try #require(saved.setting(.stack, to: nil))
    let reassigned = try #require(off.setting(.pause, to: custom))
    reassigned.save(to: defaults)
    let restored = KeyBindings.load(from: defaults)
    #expect(restored.active(.pause) == custom && restored.active(.stack) == nil)
    #expect(restored[.stack] == custom)
    #expect(restored.setting(.stack, to: custom) == nil)
}

@Test func shortcutsReservePasteAndPreventShelfConflicts() throws {
    let settings = KeyBindings()
    for action in Shortcut.allCases where action != .next {
        #expect(settings.setting(action, to: .pasteNext) == nil)
    }
    let disabled = try #require(settings.setting(.next, to: nil))
    #expect(disabled.active(.next) == nil && disabled.active(.all) == .pasteAll)
    #expect(disabled.setting(.next, to: .pasteNext) == settings)
    #expect(disabled.setting(.next, to: .pasteAll) == nil)
    let redo = KeyChord(key: kVK_ANSI_Z, modifiers: shiftKey | cmdKey, character: "Z")
    #expect(disabled.setting(.pause, to: redo) == nil)
    let custom = try #require(disabled.setting(.all, to: .alternate))
    #expect(custom.setting(.pause, to: .pasteAll)?.active(.pause) == .pasteAll)
}

@Test func keepOlderGlobalShortcutsButPreventNewConflictsWithFindPrevious() throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let previous = KeyChord(key: kVK_ANSI_G, modifiers: shiftKey | cmdKey, character: "G")
    let legacy = KeyBindings(panel: previous, stack: .alternate)
    legacy.save(to: defaults)
    let restored = KeyBindings.load(from: defaults)
    #expect(restored == legacy)
    #expect(restored.setting(.pause, to: .pause)?.active(.panel) == previous)
    #expect(KeyBindings().setting(.panel, to: previous) == nil)
    #expect(KeyBindings().setting(.stack, to: previous) == nil)
    #expect(KeyBindings().setting(.pause, to: previous) == nil)
    // The stack's paste shortcuts are already off whenever a draft is open.
    #expect(KeyBindings().setting(.all, to: previous)?.active(.all) == previous)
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

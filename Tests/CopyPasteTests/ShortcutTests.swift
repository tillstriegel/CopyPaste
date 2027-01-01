import AppKit
import Carbon
import Testing
@testable import CopyPaste

@MainActor @Test func shelfHintsOnlyOfferShortcutsThatFitTheCurrentBindings() throws {
    try withHistory { history, _ in
        let defaults = history.bindings
        #expect(history.shelfShortcut == .panel && history.suggestedShelfShortcut == nil)
        #expect(history.addToStackTitle.contains(defaults.stack.label))
        history.unavailableShortcuts = [.stack]
        #expect(history.shelfShortcut == .panel && history.suggestedShelfShortcut == nil)
        #expect(history.addToStackTitle == "Add to Stack")
        history.unavailableShortcuts = [.panel, .stack]
        #expect(history.shelfShortcut == nil && history.suggestedShelfShortcut == .alternate)
        #expect(KeyBindings.load(from: history.defaults) == defaults)
        history.bindings = try #require(defaults.setting(.all, to: .alternate))
        #expect(history.suggestedShelfShortcut == nil)
        history.bindings = try #require(defaults.setting(.panel, to: .alternate))
        #expect(history.suggestedShelfShortcut == .panel)
        history.unavailableShortcuts = []
        #expect(history.shelfShortcut == .alternate && history.shortcutWarning == nil)
        #expect(history.addToStackTitle.contains(defaults.stack.label))
        history.bindings = try #require(defaults.setting(.panel, to: nil))
        #expect(history.shelfShortcut == nil && history.suggestedShelfShortcut == nil)
    }
}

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

@Test func moveToProjectKeepsAnExistingAssignmentOfItsNewDefaultKey() throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let chord = KeyChord(key: kVK_ANSI_D, modifiers: shiftKey | cmdKey, character: "D")
    for existing in [Shortcut.stack, .edit] {
        var old = KeyBindings(panel: .alternate)
        old[existing] = chord
        old.save(to: defaults)
        let loaded = KeyBindings.load(from: defaults)
        #expect(loaded.panel == .alternate && loaded.active(existing) == chord)
        #expect(loaded.active(.moveToProject) == nil)
        #expect(loaded.setting(.moveToProject, to: chord) == nil)
    }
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

@Test func fillFieldsFromTheShelfRespectsExistingAssignments() throws {
    let fill = KeyChord(key: kVK_ANSI_F, modifiers: shiftKey | cmdKey, character: "F")
    let settings = KeyBindings()
    #expect(settings.canFillFieldsFromShelf)
    let changed = try #require(settings.setting(.edit, to: fill))
    #expect(!changed.canFillFieldsFromShelf)
    #expect(changed.fillFieldsTitle == "Fill In Fields…")
    #expect(changed.setting(.edit, to: nil)?.canFillFieldsFromShelf == true)
    #expect(!KeyBindings(panel: fill).canFillFieldsFromShelf)
    #expect(settings.setting(.all, to: fill)?.canFillFieldsFromShelf == true)
}

@Test func keepOlderGlobalShortcutsButPreventNewConflictsWithDraftCommands() throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    for (key, letter) in [(kVK_ANSI_G, "G"), (kVK_ANSI_F, "F")] {
        let command = KeyChord(key: key, modifiers: shiftKey | cmdKey, character: letter)
        let legacy = KeyBindings(panel: command, stack: .alternate)
        legacy.save(to: defaults)
        let restored = KeyBindings.load(from: defaults)
        #expect(restored == legacy)
        #expect(restored.setting(.pause, to: .pause)?.active(.panel) == command)
        #expect(KeyBindings().setting(.panel, to: command) == nil)
        #expect(KeyBindings().setting(.stack, to: command) == nil)
        #expect(KeyBindings().setting(.pause, to: command) == nil)
        // The stack's paste shortcuts are already off whenever a draft is open.
        #expect(KeyBindings().setting(.all, to: command)?.active(.all) == command)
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

@Test func shelfShortcutsCanMoveWithoutTakingOverAppOrGlobalCommands() throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let bindings = KeyBindings()
    let list = try #require(bindings.active(.toggleList))
    #expect(bindings.setting(.edit, to: list) == nil)
    let off = try #require(bindings.setting(.toggleList, to: nil))
    let reassigned = try #require(off.setting(.edit, to: list))
    #expect(reassigned.title("Open List", for: .toggleList) == "Open List")
    #expect(reassigned.title("Edit", for: .edit).contains("⌘L"))
    #expect(reassigned.setting(.toggleList, to: list) == nil)
    let custom = try #require(reassigned.setting(.findProject, to: .alternate))
    custom.save(to: defaults)
    let restored = KeyBindings.load(from: defaults)
    #expect(restored == custom && restored[.toggleList] == list)
    #expect(restored.setting(.panel, to: .alternate) == nil)
    #expect(restored.setting(.edit, to: .stack) == nil)
    #expect(restored.setting(.edit, to: .pasteAll) == nil)
    for (key, letter) in [(kVK_ANSI_C, "c"), (kVK_ANSI_Z, "z"), (kVK_ANSI_1, "1"),
                          (kVK_ANSI_A, "a"), (kVK_ANSI_0, "0"), (kVK_ANSI_F, "f"),
                          (kVK_ANSI_Q, "q"), (kVK_ANSI_W, "w"), (kVK_ANSI_V, "v")] {
        let chord = KeyChord(key: key, modifiers: cmdKey, character: letter)
        #expect(restored.setting(.pin, to: chord) == nil)
    }
}

@Test func alternateLayoutsKeepEarlierGlobalKeysAndDistinguishShelfLetters() throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    // On Dvorak the physical L key types N. Earlier versions accepted this
    // binding for the global panel because they checked only the key code.
    let panel = KeyChord(key: kVK_ANSI_L, modifiers: cmdKey | shiftKey, character: "n")
    let legacy = try PropertyListEncoder().encode(["panel": panel, "stack": KeyChord.stack])
    defaults.set(legacy, forKey: "keyBindings")
    let restored = KeyBindings.load(from: defaults)
    #expect(restored.active(.panel) == panel)
    #expect(restored.active(.newProject) == nil)
    #expect(restored.setting(.newProject, to: Shortcut.newProject.standard) == nil)
    let remapped = KeyChord(key: kVK_ANSI_N, modifiers: cmdKey, character: "b")
    let custom = try #require(restored.setting(.toggleList, to: remapped))
    #expect(custom.active(.newText)?.character.lowercased() == "n")
    custom.save(to: defaults)
    #expect(KeyBindings.load(from: defaults) == custom)
}

@MainActor @Test func shelfCommandsFollowLettersAndRequireTheirExactModifiers() throws {
    func event(_ key: Int, _ text: String, _ flags: NSEvent.ModifierFlags) throws -> NSEvent {
        try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                                     windowNumber: 0, context: nil, characters: text, charactersIgnoringModifiers: text,
                                     isARepeat: false, keyCode: UInt16(key)))
    }
    let bindings = KeyBindings()
    #expect(try bindings.shelfCommand(for: event(kVK_ANSI_L, "p", .command)) == .findProject)
    #expect(try bindings.shelfCommand(for: event(kVK_ANSI_N, "N", [.command, .shift])) == .newProject)
    let record = try event(kVK_ANSI_J, "j", .command)
    let chord = try #require(KeyChord.recorded(from: record, for: .pin))
    #expect(KeyChord.recorded(from: record, for: .panel) == nil)
    let updated = try #require(bindings.setting(.pin, to: chord))
    #expect(updated.shelfCommand(for: record) == .pin)
    #expect(try updated.shelfCommand(for: event(kVK_ANSI_J, "j", [.command, .control])) == nil)
    #expect(try updated.shelfCommand(for: event(kVK_ANSI_D, "d", .command)) == nil)
    #expect(try updated.shelfCommand(for: event(kVK_ANSI_O, "o", [])) == nil)
    #expect(try updated.shelfCommand(for: event(kVK_ANSI_J, "j", [.command, .function])) == nil)
    let shiftedNumber = KeyChord(key: kVK_ANSI_1, modifiers: controlKey | shiftKey, character: "1")
    let numbered = try #require(updated.setting(.reveal, to: shiftedNumber))
    #expect(try numbered.shelfCommand(for: event(kVK_ANSI_1, "!", [.control, .shift])) == .reveal)
}

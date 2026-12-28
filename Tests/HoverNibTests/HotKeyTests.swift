import AppKit
import Carbon.HIToolbox
import Testing
@testable import HoverNib

struct HotKeyTests {
    @Test func defaultCombination() {
        #expect(Shortcut.standard.display == "⌃⌥A")
        #expect(Shortcut.standard.keyEquivalent == "a")
        #expect(Shortcut.standard.modifiers == [.control, .option])
    }

    @Test func readsPhysicalKeyUnderInputMethod() throws {
        let event = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [.command, .shift, .capsLock],
            timestamp: 0, windowNumber: 0, context: nil, characters: "！",
            charactersIgnoringModifiers: "!", isARepeat: false, keyCode: UInt16(kVK_ANSI_1)
        ))
        let shortcut = try #require(Shortcut(event: event))
        #expect(shortcut.display == "⇧⌘1")
        #expect(shortcut.modifiers == [.shift, .command])
    }

    @Test func rejectsInvalidOrReservedKeys() {
        #expect(Shortcut(code: kVK_ANSI_A, modifiers: []) == nil)
        #expect(Shortcut(code: kVK_ANSI_R, modifiers: [.shift, .capsLock]) == nil)
        #expect(Shortcut(code: kVK_ANSI_Z, modifiers: .command) == nil)
        #expect(Shortcut(code: kVK_Escape, modifiers: .control) == nil)
    }

    @Test func roundTripAndDamagedPreferences() throws {
        let domain = "HoverNibTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let custom = try #require(Shortcut(code: kVK_ANSI_K, modifiers: [.control, .shift]))
        custom.save(to: defaults)
        #expect(Shortcut.load(from: defaults) == custom)
        defaults.set(["code": kVK_ANSI_K, "modifiers": -1], forKey: "shortcut")
        #expect(Shortcut.load(from: defaults) == .standard)
    }
}

extension HotKeyTests {
    @Test func protectsCommonEditingCommandsAndDamagedFlags() throws {
        for code in [kVK_ANSI_A, kVK_ANSI_C, kVK_ANSI_V, kVK_ANSI_X, kVK_ANSI_Z, kVK_ANSI_Q, kVK_ANSI_W] {
            #expect(Shortcut(code: code, modifiers: .command) == nil)
        }
        for code in [kVK_ANSI_Z, kVK_ANSI_V, kVK_ANSI_Q] {
            #expect(Shortcut(code: code, modifiers: [.command, .shift]) == nil)
        }
        let domain = "HoverNibTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let flags: NSEvent.ModifierFlags = [.control, .capsLock]
        defaults.set(["code": kVK_ANSI_M, "modifiers": Int(flags.rawValue)], forKey: "shortcut")
        #expect(Shortcut.load(from: defaults) == .standard)
        defaults.set(["code": -1, "modifiers": Int.max], forKey: "shortcut")
        #expect(Shortcut.load(from: defaults) == .standard)
    }
}

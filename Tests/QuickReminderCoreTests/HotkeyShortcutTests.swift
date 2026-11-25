import Carbon
import Testing

@testable import QuickReminderCore

/// Display string, default value, JSON round-trip and validity for
/// `HotkeyManager.Shortcut`. Ported 1:1 from the old `Tests/QuickReminderTests.swift`
/// assertion runner.
struct HotkeyShortcutTests {

    @Test func displayStringRendersSymbolsAndKey() {
        let sc = HotkeyManager.Shortcut(keyCode: 15, modifiers: UInt32(cmdKey | shiftKey))
        #expect(sc.displayString.contains("⌘") && sc.displayString.contains("⇧") && sc.displayString.hasSuffix("R"),
                "⇧⌘R renders as symbols + R, got \(sc.displayString)")
    }

    @Test func defaultShortcutIsShiftCommandR() {
        let sc = HotkeyManager.Shortcut(keyCode: 15, modifiers: UInt32(cmdKey | shiftKey))
        #expect(HotkeyManager.Shortcut.default == sc, "default shortcut is ⇧⌘R")
    }

    @Test func shortcutRoundTripsThroughJSON() {
        let sc = HotkeyManager.Shortcut(keyCode: 15, modifiers: UInt32(cmdKey | shiftKey))
        let data = try? JSONEncoder().encode(sc)
        #expect(data.flatMap { try? JSONDecoder().decode(HotkeyManager.Shortcut.self, from: $0) } == sc,
                "shortcut round-trips through JSON")
    }

    @Test(arguments: [
        (UInt32(cmdKey), true),
        (UInt32(controlKey), true),
        (UInt32(optionKey), true),
        (UInt32(shiftKey), false),
        (UInt32(0), false),
    ])
    func isValidRequiresCommandControlOrOption(modifiers: UInt32, expected: Bool) {
        let sc = HotkeyManager.Shortcut(keyCode: 15, modifiers: modifiers)
        #expect(sc.isValid == expected)
    }
}

/// The recorder refuses combos the system or every text field already owns (⌘V, ⌘Q, ⌘Tab…):
/// registered globally they would silently break paste, quit, the app switcher everywhere.
struct HotkeyReservedShortcutTests {

    private static let cmd = UInt32(cmdKey), shift = UInt32(shiftKey), opt = UInt32(optionKey), ctrl = UInt32(controlKey)

    @Test(arguments: [
        (UInt32(9), cmd),            // ⌘V paste
        (UInt32(8), cmd),            // ⌘C copy
        (UInt32(7), cmd),            // ⌘X cut
        (UInt32(6), cmd),            // ⌘Z undo
        (UInt32(6), cmd | shift),    // ⇧⌘Z redo
        (UInt32(0), cmd),            // ⌘A select all
        (UInt32(12), cmd),           // ⌘Q quit
        (UInt32(13), cmd),           // ⌘W close
        (UInt32(4), cmd),            // ⌘H hide
        (UInt32(46), cmd),           // ⌘M minimise
        (UInt32(48), cmd),           // ⌘Tab app switcher
        (UInt32(48), cmd | shift),   // ⇧⌘Tab
        (UInt32(49), cmd),           // ⌘Space Spotlight
        (UInt32(49), ctrl),          // ⌃Space input source
        (UInt32(50), cmd),           // ⌘` window cycling
        (UInt32(53), cmd | opt),     // ⌥⌘Esc force quit
        (UInt32(20), cmd | shift),   // ⇧⌘3 screenshot
        (UInt32(21), cmd | shift),   // ⇧⌘4
        (UInt32(23), cmd | shift),   // ⇧⌘5
        (UInt32(12), cmd | shift),   // ⇧⌘Q log out
        (UInt32(12), cmd | ctrl),    // ⌃⌘Q lock screen
        (UInt32(123), cmd),          // ⌘← line start
        (UInt32(124), opt),          // ⌥→ word
        (UInt32(51), cmd),           // ⌘⌫
    ])
    func systemAndEditingShortcutsAreReserved(keyCode: UInt32, modifiers: UInt32) {
        #expect(HotkeyManager.Shortcut(keyCode: keyCode, modifiers: modifiers).isReserved)
    }

    @Test(arguments: [
        HotkeyManager.Shortcut.default,                                    // ⇧⌘R
        HotkeyManager.Shortcut(keyCode: 15, modifiers: cmd | opt),         // ⌥⌘R
        HotkeyManager.Shortcut(keyCode: 9, modifiers: cmd | opt | ctrl),   // ⌃⌥⌘V
        HotkeyManager.Shortcut(keyCode: 49, modifiers: opt),               // ⌥Space
    ])
    func ordinaryCombosAreNotReserved(_ shortcut: HotkeyManager.Shortcut) {
        #expect(!shortcut.isReserved)
    }

    @Test func warningNamesTheReservedComboAndTheKeptOne() {
        let paste = HotkeyManager.Shortcut(keyCode: 9, modifiers: Self.cmd)
        let text = HotkeyManager.warningText(current: .default, rejection: .reserved(paste), registrationFailed: false)
        #expect(text == "⌘V is a system or editing shortcut; ⇧⌘R kept.")
    }

    @Test func warningForACombinationInUseIsUnchanged() {
        let taken = HotkeyManager.Shortcut(keyCode: 15, modifiers: Self.cmd | Self.opt)
        #expect(HotkeyManager.warningText(current: .default, rejection: .inUse(taken), registrationFailed: true)
                == "⌥⌘R is in use by another app; ⇧⌘R kept.")
        #expect(HotkeyManager.warningText(current: .default, rejection: nil, registrationFailed: true)
                == "⇧⌘R is in use by another app.")
        #expect(HotkeyManager.warningText(current: .default, rejection: nil, registrationFailed: false) == nil)
    }
}

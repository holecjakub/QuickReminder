import AppKit
import Carbon
import SwiftUI

/// A zero-dependency global hotkey manager built directly on the Carbon
/// `RegisterEventHotKey` / `InstallEventHandler` APIs. Replaces the
/// `KeyboardShortcuts` SPM package.
@MainActor
final class HotkeyManager {
    static let shared = HotkeyManager()

    /// A single global keyboard shortcut, persisted in `UserDefaults`.
    struct Shortcut: Codable, Hashable {
        var keyCode: UInt32
        /// Carbon modifier flags: `cmdKey`, `shiftKey`, `optionKey`, `controlKey` (bitwise OR'd).
        var modifiers: UInt32

        /// Default shortcut: ⇧⌘R (keyCode 15 = R).
        static let `default` = Shortcut(keyCode: 15, modifiers: UInt32(cmdKey | shiftKey))

        /// A usable global shortcut needs at least one of ⌘, ⌃ or ⌥; Shift alone or no modifier
        /// would capture ordinary typing in every app.
        var isValid: Bool {
            modifiers & UInt32(cmdKey | controlKey | optionKey) != 0
        }

        /// A combo the system or every text field already owns (⌘V, ⌘Q, ⌘Tab, ⌘Space, ⇧⌘4, ⌘←…).
        /// Carbon happily registers most of them, and a global hotkey on one would silently break
        /// paste, quit, the app switcher or text navigation in every app, so the recorder refuses them.
        var isReserved: Bool { Self.reserved.contains(self) }

        private static let reserved: Set<Shortcut> = {
            let cmd = UInt32(cmdKey), shift = UInt32(shiftKey), opt = UInt32(optionKey), ctrl = UInt32(controlKey)
            var set = Set<Shortcut>()
            // ⌘ + key: edit (A C V X Z), file / window / app (N O P S T W Q H M F , `), Tab, Space.
            for key: UInt32 in [0, 8, 9, 7, 6, 45, 31, 35, 1, 17, 13, 12, 4, 46, 3, 43, 50, 48, 49] {
                set.insert(Shortcut(keyCode: key, modifiers: cmd))
            }
            // ⇧⌘: redo, previous window / app, screenshots (3 4 5), log out, help (/).
            for key: UInt32 in [6, 50, 48, 20, 21, 23, 12, 44] {
                set.insert(Shortcut(keyCode: key, modifiers: cmd | shift))
            }
            set.insert(Shortcut(keyCode: 53, modifiers: cmd | opt))     // ⌥⌘Esc force quit
            set.insert(Shortcut(keyCode: 2, modifiers: cmd | opt))      // ⌥⌘D Dock
            set.insert(Shortcut(keyCode: 12, modifiers: cmd | ctrl))    // ⌃⌘Q lock screen
            set.insert(Shortcut(keyCode: 3, modifiers: cmd | ctrl))     // ⌃⌘F full screen
            set.insert(Shortcut(keyCode: 49, modifiers: cmd | ctrl))    // ⌃⌘Space emoji
            set.insert(Shortcut(keyCode: 49, modifiers: ctrl))          // ⌃Space input source
            set.insert(Shortcut(keyCode: 49, modifiers: ctrl | opt))    // ⌃⌥Space next input source
            // Text navigation / deletion: ⌘ or ⌥ (± ⇧) with the arrows and Delete.
            for key: UInt32 in [123, 124, 125, 126, 51, 117] {
                for mods in [cmd, opt, cmd | shift, opt | shift] {
                    set.insert(Shortcut(keyCode: key, modifiers: mods))
                }
            }
            return set
        }()

        var displayString: String {
            var result = ""
            if modifiers & UInt32(controlKey) != 0 { result += "⌃" }
            if modifiers & UInt32(optionKey) != 0 { result += "⌥" }
            if modifiers & UInt32(shiftKey) != 0 { result += "⇧" }
            if modifiers & UInt32(cmdKey) != 0 { result += "⌘" }
            result += Self.keyCodeToString(keyCode)
            return result
        }

        /// Best-effort mapping from a virtual keyCode to a human-readable label.
        static func keyCodeToString(_ keyCode: UInt32) -> String {
            let map: [UInt32: String] = [
                0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X", 8: "C", 9: "V",
                11: "B", 12: "Q", 13: "W", 14: "E", 15: "R", 16: "Y", 17: "T", 18: "1", 19: "2",
                20: "3", 21: "4", 22: "6", 23: "5", 24: "=", 25: "9", 26: "7", 27: "-", 28: "8",
                29: "0", 30: "]", 31: "O", 32: "U", 33: "[", 34: "I", 35: "P", 37: "L", 38: "J",
                39: "'", 40: "K", 41: ";", 42: "\\", 43: ",", 44: "/", 45: "N", 46: "M", 47: ".",
                50: "`", 65: ".", 67: "*", 69: "+", 71: "Clear", 75: "/", 76: "Enter", 78: "-",
                81: "=", 82: "0", 83: "1", 84: "2", 85: "3", 86: "4", 87: "5", 88: "6", 89: "7",
                91: "8", 92: "9", 36: "Return", 48: "Tab", 49: "Space", 51: "Delete", 53: "Escape",
                123: "←", 124: "→", 125: "↓", 126: "↑",
            ]
            return map[keyCode] ?? "Key\(keyCode)"
        }
    }

    /// Why the combination the user last recorded was not taken (the previous one is kept).
    enum Rejection: Equatable {
        /// Another app already owns it (registration failed).
        case inUse(Shortcut)
        /// A system or editing shortcut (`Shortcut.isReserved`); never registered.
        case reserved(Shortcut)
    }

    /// The recorder's warning line, or nil when there is nothing to warn about.
    nonisolated static func warningText(current: Shortcut, rejection: Rejection?, registrationFailed: Bool) -> String? {
        switch rejection {
        case .reserved(let rejected):
            return "\(rejected.displayString) is a system or editing shortcut; \(current.displayString) kept."
        case .inUse(let rejected):
            return "\(rejected.displayString) is in use by another app; \(current.displayString) kept."
        case nil:
            return registrationFailed ? "\(current.displayString) is in use by another app." : nil
        }
    }

    private static let defaultsKey = "hotkey"

    var onPressed: (() -> Void)?

    var shortcut: Shortcut {
        get {
            if let data = UserDefaults.standard.data(forKey: Self.defaultsKey),
                let decoded = try? JSONDecoder().decode(Shortcut.self, from: data),
                decoded.isValid
            {
                return decoded
            }
            return .default
        }
        set {
            defer { NotificationCenter.default.post(name: .hotkeyShortcutDidChange, object: nil) }
            if newValue.isReserved {
                // Never registered: a global hotkey on ⌘V / ⌘Q / ⌘Tab… would break it everywhere.
                rejection = .reserved(newValue)
                return
            }
            let previous = shortcut
            persist(newValue)
            register()
            if registrationFailed, newValue != previous {
                // The new combo is owned by another app: keep the old, working one and
                // remember what was rejected so the recorder can say so.
                rejection = .inUse(newValue)
                persist(previous)
                register()
                registrationFailed = true
            } else {
                rejection = nil
            }
        }
    }

    /// The recorder's warning for the current state (see `warningText`).
    var warningText: String? {
        Self.warningText(current: shortcut, rejection: rejection, registrationFailed: registrationFailed)
    }

    private var hotKeyRef: EventHotKeyRef?
    private var eventHandlerRef: EventHandlerRef?
    private static let hotKeySignature: FourCharCode = {
        // "QRHK" packed into a FourCharCode.
        let chars: [Character] = ["Q", "R", "H", "K"]
        var result: FourCharCode = 0
        for char in chars {
            result = (result << 8) + FourCharCode(char.asciiValue ?? 0)
        }
        return result
    }()
    private static let hotKeyID: UInt32 = 1

    private init() {}

    func register() {
        unregister()

        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let selfPointer = Unmanaged.passUnretained(self).toOpaque()

        let handlerStatus = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, eventRef, userData in
                guard let eventRef, let userData else { return noErr }
                var hotKeyID = EventHotKeyID()
                let status = GetEventParameter(
                    eventRef,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                guard status == noErr, hotKeyID.id == HotkeyManager.hotKeyID else { return noErr }

                let manager = Unmanaged<HotkeyManager>.fromOpaque(userData).takeUnretainedValue()
                DispatchQueue.main.async {
                    manager.onPressed?()
                }
                return noErr
            },
            1,
            &eventType,
            selfPointer,
            &eventHandlerRef
        )

        guard handlerStatus == noErr else { registrationFailed = true; return }

        let current = shortcut
        var hotKeyRefLocal: EventHotKeyRef?
        let registerStatus = RegisterEventHotKey(
            current.keyCode,
            current.modifiers,
            EventHotKeyID(signature: Self.hotKeySignature, id: Self.hotKeyID),
            GetApplicationEventTarget(),
            0,
            &hotKeyRefLocal
        )

        if registerStatus == noErr {
            hotKeyRef = hotKeyRefLocal
            registrationFailed = false
        } else {
            // Typically the combination is already owned by another app.
            registrationFailed = true
        }
    }

    /// True when the current shortcut could not be registered system-wide.
    private(set) var registrationFailed = false
    /// The combination the user last tried and why it was not taken.
    private(set) var rejection: Rejection?

    private func persist(_ value: Shortcut) {
        if let data = try? JSONEncoder().encode(value) {
            UserDefaults.standard.set(data, forKey: Self.defaultsKey)
        }
    }

    func unregister() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }
        if let eventHandlerRef {
            RemoveEventHandler(eventHandlerRef)
            self.eventHandlerRef = nil
        }
    }
}

extension Notification.Name {
    /// The user recorded a new global shortcut (taken or refused); `HotkeyManager.shared.shortcut`
    /// is the one in force. The status item's tooltip follows it.
    static let hotkeyShortcutDidChange = Notification.Name("HotkeyShortcutDidChange")
}

/// A small SwiftUI control that shows the current global shortcut and lets
/// the user record a new one by pressing a key combination.
struct HotkeyRecorderView: View {
    @State private var shortcut: HotkeyManager.Shortcut = HotkeyManager.shared.shortcut
    @State private var isRecording = false
    @State private var localMonitor: Any?
    @State private var clickMonitor: Any?
    @State private var warning = HotkeyManager.shared.warningText

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button(action: startRecording) {
                Text(isRecording ? "Press a key combination…" : shortcut.displayString)
                    .frame(minWidth: 120)
            }
            if let warning {
                Text(warning)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
        .onDisappear { stopRecording() }
    }

    private func startRecording() {
        guard !isRecording else { return }
        isRecording = true

        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            defer { stopRecording() }

            var modifiers: UInt32 = 0
            let flags = event.modifierFlags
            if flags.contains(.command) { modifiers |= UInt32(cmdKey) }
            if flags.contains(.shift) { modifiers |= UInt32(shiftKey) }
            if flags.contains(.option) { modifiers |= UInt32(optionKey) }
            if flags.contains(.control) { modifiers |= UInt32(controlKey) }

            // Esc cancels; a combo without ⌘/⌃/⌥ (bare key, Shift-only) would hijack typing system-wide.
            if event.keyCode == 53 { return nil }
            guard HotkeyManager.Shortcut(keyCode: UInt32(event.keyCode), modifiers: modifiers).isValid else { return event }

            let newShortcut = HotkeyManager.Shortcut(
                keyCode: UInt32(event.keyCode),
                modifiers: modifiers
            )
            // A reserved (system / editing) or taken combo is refused; the warning says which.
            HotkeyManager.shared.shortcut = newShortcut
            shortcut = HotkeyManager.shared.shortcut   // the one actually registered
            warning = HotkeyManager.shared.warningText
            return nil
        }
        // Clicking anywhere else cancels recording so the monitor never eats a stray key.
        clickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { event in
            stopRecording()
            return event
        }
    }

    private func stopRecording() {
        isRecording = false
        if let localMonitor {
            NSEvent.removeMonitor(localMonitor)
            self.localMonitor = nil
        }
        if let clickMonitor {
            NSEvent.removeMonitor(clickMonitor)
            self.clickMonitor = nil
        }
    }
}

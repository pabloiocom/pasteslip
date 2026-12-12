import AppKit
import Carbon.HIToolbox
import PasteSlipCore

struct ShortcutError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

extension ShortcutModifiers {
    init(_ flags: NSEvent.ModifierFlags) {
        self = []
        if flags.contains(.control) { insert(.control) }
        if flags.contains(.option) { insert(.option) }
        if flags.contains(.shift) { insert(.shift) }
        if flags.contains(.command) { insert(.command) }
    }

    var eventFlags: NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if contains(.control) { flags.insert(.control) }
        if contains(.option) { flags.insert(.option) }
        if contains(.shift) { flags.insert(.shift) }
        if contains(.command) { flags.insert(.command) }
        return flags
    }

    var carbonFlags: UInt32 {
        var flags = 0
        if contains(.control) { flags |= controlKey }
        if contains(.option) { flags |= optionKey }
        if contains(.shift) { flags |= shiftKey }
        if contains(.command) { flags |= cmdKey }
        return UInt32(flags)
    }
}

/// Key equivalents are characters in AppKit, but Carbon hotkeys use physical
/// key codes. Translate on demand so the menus follow the keyboard layout.
private enum ShortcutKey {
    static func character(_ code: UInt16) -> String {
        switch Int(code) {
        case kVK_Delete: return "\u{8}"
        case kVK_ForwardDelete: return "\u{f728}"
        case kVK_Return, kVK_ANSI_KeypadEnter: return "\r"
        case kVK_Tab: return "\t"
        case kVK_Escape: return "\u{1b}"
        case kVK_LeftArrow: return "\u{f702}"
        case kVK_RightArrow: return "\u{f703}"
        case kVK_DownArrow: return "\u{f701}"
        case kVK_UpArrow: return "\u{f700}"
        case kVK_Home: return "\u{f729}"
        case kVK_End: return "\u{f72b}"
        case kVK_PageUp: return "\u{f72c}"
        case kVK_PageDown: return "\u{f72d}"
        default: break
        }
        let functionKeys = [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6,
                            kVK_F7, kVK_F8, kVK_F9, kVK_F10, kVK_F11, kVK_F12,
                            kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18,
                            kVK_F19, kVK_F20]
        if let index = functionKeys.firstIndex(of: Int(code)) {
            return String(UnicodeScalar(0xf704 + index)!)
        }

        let layout = TISCopyCurrentKeyboardLayoutInputSource().takeRetainedValue()
        let fallback = TISCopyCurrentASCIICapableKeyboardLayoutInputSource().takeRetainedValue()
        guard let pointer = TISGetInputSourceProperty(layout, kTISPropertyUnicodeKeyLayoutData)
                ?? TISGetInputSourceProperty(fallback, kTISPropertyUnicodeKeyLayoutData)
        else { return "" }
        let data = Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue()
        guard let bytes = CFDataGetBytePtr(data) else { return "" }
        let keyboard = UnsafeRawPointer(bytes).assumingMemoryBound(to: UCKeyboardLayout.self)
        var deadKeyState: UInt32 = 0
        var length = 0
        var characters = [UniChar](repeating: 0, count: 8)
        let status = UCKeyTranslate(keyboard, code, UInt16(kUCKeyActionDisplay), 0,
                                    UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysMask),
                                    &deadKeyState, characters.count, &length, &characters)
        guard status == noErr, length > 0 else { return "" }
        return String(utf16CodeUnits: characters, count: length).lowercased()
    }

    static func label(_ character: String) -> String {
        switch character {
        case "\u{8}": return "⌫"
        case "\u{f728}": return "⌦"
        case "\r": return "↩"
        case "\t": return "⇥"
        case "\u{1b}": return "⎋"
        case " ": return "Space"
        case "\u{f702}": return "←"
        case "\u{f703}": return "→"
        case "\u{f701}": return "↓"
        case "\u{f700}": return "↑"
        case "\u{f729}": return "Home"
        case "\u{f72b}": return "End"
        case "\u{f72c}": return "Page Up"
        case "\u{f72d}": return "Page Down"
        default:
            if let value = character.unicodeScalars.first?.value, (0xf704...0xf717).contains(value) {
                return "F\(value - 0xf704 + 1)"
            }
            return character.uppercased()
        }
    }
}

final class ShortcutSettings {
    static let shared = ShortcutSettings()
    static let didChange = Notification.Name("PasteSlip.shortcutBindingsDidChange")
    private let defaultsKey = "shortcutBindings.v1"
    private(set) var bindings: ShortcutBindings
    var installGlobals: (([ShortcutAction: ShortcutBinding]) throws -> Void)?
    private var recording = false
    private var layoutObserver: NSObjectProtocol?

    private init() {
        let data = UserDefaults.standard.data(forKey: defaultsKey)
        bindings = data.flatMap { try? JSONDecoder().decode(ShortcutBindings.self, from: $0) } ?? ShortcutBindings()
        refreshLayoutDefaults()
        layoutObserver = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String),
            object: nil, queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            self.refreshLayoutDefaults()
            NotificationCenter.default.post(name: Self.didChange, object: self)
        }
    }

    private func refreshLayoutDefaults() {
        let actions: [String: ShortcutAction] = ["p": .togglePin, "q": .quit, ",": .preferences,
                                               "e": .editImage, "c": .copyImageText]
        var remaining = actions
        for code: UInt16 in 0..<128 {
            if let action = remaining.removeValue(forKey: ShortcutKey.character(code)) {
                bindings.setDefaultKeyCode(code, for: action)
            }
            if remaining.isEmpty { break }
        }
        // Some input sources have no Latin mapping for an individual command.
        for action in remaining.values {
            if let code = action.original.keyCode { bindings.setDefaultKeyCode(code, for: action) }
        }
    }

    func display(for action: ShortcutAction, suffix: String? = nil) -> String {
        let binding = bindings[action]
        let key = suffix ?? binding.keyCode.map { ShortcutKey.label(ShortcutKey.character($0)) }
            ?? (action == .pinnedPaste ? "letter" : "1–9")
        return binding.modifiers.symbols + key
    }

    func apply(_ action: ShortcutAction, to menuItem: NSMenuItem) {
        guard let code = bindings[action].keyCode else { return }
        menuItem.keyEquivalent = ShortcutKey.character(code)
        menuItem.keyEquivalentModifierMask = bindings[action].modifiers.eventFlags
    }

    func setRecording(_ enabled: Bool) {
        guard enabled != recording else { return }
        recording = enabled
        if enabled {
            // Release both Carbon registrations so the recorder can receive
            // even the user's current global shortcuts as normal key events.
            try? installGlobals?([:])
        } else {
            activateGlobals()
        }
    }

    func activateGlobals() {
        let requested = globals(for: bindings)
        do {
            try installGlobals?(requested)
        } catch {
            // A different app can claim one combination while PasteSlip is
            // closed. Keep whichever global commands macOS still accepts.
            var installed: [ShortcutAction: ShortcutBinding] = [:]
            for action in [ShortcutAction.openHistory, .captureDisplay] {
                var candidate = installed
                candidate[action] = requested[action]
                do {
                    try installGlobals?(candidate)
                    installed = candidate
                } catch {
                    NSLog("PasteSlip: %@", error.localizedDescription)
                }
            }
        }
    }

    func record(_ event: NSEvent, for action: ShortcutAction) throws {
        let modifiers = ShortcutModifiers(event.modifierFlags)
        guard !modifiers.intersection([.command, .control, .option]).isEmpty else {
            throw ShortcutError("Include Command, Control, or Option in the shortcut.")
        }
        let key = ShortcutKey.character(event.keyCode)
        guard key.count == 1 else { throw ShortcutError("Choose a letter, number, or keyboard key.") }
        if action.isFamily {
            if action == .pinnedPaste {
                guard key.count == 1, ("a"..."z").contains(key) else {
                    throw ShortcutError("Press a letter with the modifiers you want for pinned items.")
                }
            } else if ShortcutBindings.digit(for: event.keyCode) == nil {
                throw ShortcutError("Press a number from 1 to 9 with the modifiers you want for history items.")
            }
        }
        let candidate = ShortcutBinding(action.isFamily ? nil : event.keyCode, modifiers)
        if let other = bindings.conflict(for: action, binding: candidate, character: ShortcutKey.character) {
            throw ShortcutError("This combination overlaps with “\(other.title)”. Choose another shortcut.")
        }

        // Do not swallow search-field editing or the system logout shortcut.
        let editing = ["a", "c", "v", "x", "z"]
        if modifiers == .command && ((action == .pinnedPaste) || (!action.isFamily && editing.contains(key)))
            || !action.isFamily && modifiers == [.shift, .command] && ["z", "q"].contains(key) {
            throw ShortcutError("macOS uses this combination. Choose another shortcut.")
        }
        var updated = bindings
        updated[action] = candidate
        try commit(updated)
    }

    func reset() throws {
        var updated = bindings
        updated.reset()
        try commit(updated)
    }

    private func globals(for bindings: ShortcutBindings) -> [ShortcutAction: ShortcutBinding] {
        [.openHistory: bindings[.openHistory], .captureDisplay: bindings[.captureDisplay]]
    }

    private func commit(_ updated: ShortcutBindings) throws {
        let data = try JSONEncoder().encode(updated)
        if globals(for: updated) != globals(for: bindings) {
            // Only persist the new configuration after Carbon has accepted it.
            try installGlobals?(globals(for: updated))
        }
        bindings = updated
        UserDefaults.standard.set(data, forKey: defaultsKey)
        NotificationCenter.default.post(name: Self.didChange, object: self)
    }

    func command(for event: NSEvent) -> ShortcutAction? {
        let pressed = ShortcutBinding(event.keyCode, ShortcutModifiers(event.modifierFlags))
        return [.togglePin, .deleteItem, .clearAll, .preferences, .quit, .markItem,
                .editImage, .copyImageText, .pasteIntoChat].first { bindings[$0] == pressed }
    }

    func quickIndex(for event: NSEvent) -> Int? {
        let modifiers = ShortcutModifiers(event.modifierFlags)
        guard modifiers == bindings[.quickPaste].modifiers || modifiers == bindings[.quickPasteAlternate].modifiers
        else { return nil }
        return ShortcutBindings.digit(for: event.keyCode).map { $0 - 1 }
    }

    func pinnedLetter(for event: NSEvent) -> String? {
        guard ShortcutModifiers(event.modifierFlags) == bindings[.pinnedPaste].modifiers else { return nil }
        let key = ShortcutKey.character(event.keyCode)
        guard key.count == 1, HistoryStore.shortcutLetterPool.contains(key) else { return nil }
        return key
    }
}

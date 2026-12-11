import AppKit
import Carbon.HIToolbox
import PasteSlipCore

/// Global hotkeys via the Carbon hotkey API — the only sanctioned way to get
/// system-wide shortcuts without an event tap or extra permissions.
final class HotKeyManager {
    private static let signature = OSType(0x5053_4C50) // 'PSLP'

    private struct Registration {
        let id: UInt32
        let ref: EventHotKeyRef
    }

    private var registrations: [ShortcutBinding: Registration] = [:]
    private var actions: [UInt32: ShortcutAction] = [:]
    private var nextID: UInt32 = 1
    private var handlerRef: EventHandlerRef?
    var onPress: ((ShortcutAction) -> Void)?

    /// Acquire new combinations first, so an unavailable shortcut cannot
    /// replace a working one. Reuse registrations when actions trade keys.
    func update(_ requested: [ShortcutAction: ShortcutBinding]) throws {
        if !requested.isEmpty { try installHandlerIfNeeded() }
        var added: [ShortcutBinding: Registration] = [:]
        do {
            for (action, binding) in requested where registrations[binding] == nil {
                guard let code = binding.keyCode else { throw ShortcutError("Choose a key for this shortcut.") }
                let id = nextID
                nextID &+= 1
                let hotKeyID = EventHotKeyID(signature: Self.signature, id: id)
                var ref: EventHotKeyRef?
                // Keep the shipped default registration semantics. Require an
                // exclusive registration for a new user-selected combination.
                let options: OptionBits = binding == action.original ? 0 : OptionBits(kEventHotKeyExclusive)
                let status = RegisterEventHotKey(UInt32(code), binding.modifiers.carbonFlags, hotKeyID,
                                                 GetApplicationEventTarget(), options, &ref)
                guard status == noErr, let ref else {
                    throw ShortcutError("macOS could not register “\(action.title)”. Choose a different shortcut.")
                }
                added[binding] = Registration(id: id, ref: ref)
            }
        } catch {
            for registration in added.values { UnregisterEventHotKey(registration.ref) }
            throw error
        }

        let desired = Set(requested.values)
        for (binding, registration) in registrations where !desired.contains(binding) {
            UnregisterEventHotKey(registration.ref)
            registrations.removeValue(forKey: binding)
        }
        registrations.merge(added) { _, new in new }
        actions.removeAll()
        for (action, binding) in requested {
            if let registration = registrations[binding] { actions[registration.id] = action }
        }
    }

    private func installHandlerIfNeeded() throws {
        guard handlerRef == nil else { return }
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                      eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userData -> OSStatus in
                guard let event, let userData else { return noErr }
                var hotKeyID = EventHotKeyID()
                let status = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                guard status == noErr, hotKeyID.signature == HotKeyManager.signature else { return noErr }
                let manager = Unmanaged<HotKeyManager>.fromOpaque(userData).takeUnretainedValue()
                let id = hotKeyID.id
                DispatchQueue.main.async {
                    if let action = manager.actions[id] { manager.onPress?(action) }
                }
                return noErr
            },
            1,
            &eventType,
            Unmanaged.passUnretained(self).toOpaque(),
            &handlerRef
        )
        guard status == noErr else { throw ShortcutError("macOS could not install the global shortcut handler.") }
    }

    func unregister() {
        for registration in registrations.values { UnregisterEventHotKey(registration.ref) }
        registrations.removeAll()
        actions.removeAll()
        if let handlerRef { RemoveEventHandler(handlerRef) }
        handlerRef = nil
    }

    deinit { unregister() }
}

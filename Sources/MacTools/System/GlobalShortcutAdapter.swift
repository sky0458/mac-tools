#if os(macOS)
import Carbon.HIToolbox
import Dispatch
import MacToolsCore

private let macToolsHotKeySignature: OSType = 0x4D41_4354

@MainActor
final class GlobalShortcutAdapter {
    struct Registration {
        let id: UInt32
        let ref: EventHotKeyRef
        let shortcut: Shortcut
    }

    struct RegistrationError: Error {
        let status: OSStatus
    }

    struct Conflict: Error {
        let action: ShortcutAction
    }

    private var eventHandler: EventHandlerRef?
    private var active: [ShortcutAction: Registration] = [:]
    private var nextID: UInt32 = 1
    private var actions: [ShortcutAction: () -> Void] = [:]

    func start(_ action: ShortcutAction, perform: @escaping () -> Void) throws {
        actions[action] = perform
        guard eventHandler == nil else { return }
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let context = Unmanaged.passUnretained(self).toOpaque()
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            var hotKey = EventHotKeyID()
            let result = GetEventParameter(
                event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKey
            )
            guard result == noErr, hotKey.signature == macToolsHotKeySignature
            else { return OSStatus(eventNotHandledErr) }
            let adapter = Unmanaged<GlobalShortcutAdapter>.fromOpaque(context).takeUnretainedValue()
            let id = hotKey.id
            DispatchQueue.main.async { adapter.invoke(id: id) }
            return noErr
        }, 1, &type, context, &eventHandler)
        guard status == noErr else { throw RegistrationError(status: status) }
    }

    func register(_ shortcut: Shortcut) throws -> Registration {
        guard eventHandler != nil else { throw RegistrationError(status: OSStatus(eventNotHandledErr)) }
        if let existing = active.first(where: { $0.value.shortcut.usesSameKeys(as: shortcut) }) {
            throw Conflict(action: existing.key)
        }
        var ref: EventHotKeyRef?
        let id = nextID
        nextID &+= 1
        let status = RegisterEventHotKey(
            shortcut.keyCode, carbonModifiers(shortcut.modifiers),
            EventHotKeyID(signature: macToolsHotKeySignature, id: id),
            GetApplicationEventTarget(), OptionBits(kEventHotKeyExclusive), &ref
        )
        guard status == noErr, let ref else { throw RegistrationError(status: status) }
        return Registration(id: id, ref: ref, shortcut: shortcut)
    }

    func activate(_ registration: Registration, for action: ShortcutAction) {
        clear(action)
        active[action] = registration
    }

    func discard(_ registration: Registration) {
        UnregisterEventHotKey(registration.ref)
    }

    func clear(_ action: ShortcutAction) {
        if let registration = active.removeValue(forKey: action) { discard(registration) }
    }

    func stop(_ action: ShortcutAction) {
        clear(action)
        actions[action] = nil
        guard actions.isEmpty else { return }
        if let eventHandler { RemoveEventHandler(eventHandler) }
        eventHandler = nil
    }

    private func invoke(id: UInt32) {
        guard let action = active.first(where: { $0.value.id == id })?.key else { return }
        actions[action]?()
    }

    private func carbonModifiers(_ modifiers: Shortcut.Modifiers) -> UInt32 {
        var result: UInt32 = 0
        if modifiers.contains(.command) { result |= UInt32(cmdKey) }
        if modifiers.contains(.control) { result |= UInt32(controlKey) }
        if modifiers.contains(.option) { result |= UInt32(optionKey) }
        if modifiers.contains(.shift) { result |= UInt32(shiftKey) }
        return result
    }
}
#endif

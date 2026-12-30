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
    }

    struct RegistrationError: Error {
        let status: OSStatus
    }

    private var eventHandler: EventHandlerRef?
    private var active: Registration?
    private var nextID: UInt32 = 1
    private var action: (() -> Void)?

    func start(perform: @escaping () -> Void) throws {
        action = perform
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
        var ref: EventHotKeyRef?
        let id = nextID
        nextID &+= 1
        let status = RegisterEventHotKey(
            shortcut.keyCode, carbonModifiers(shortcut.modifiers),
            EventHotKeyID(signature: macToolsHotKeySignature, id: id),
            GetApplicationEventTarget(), OptionBits(kEventHotKeyExclusive), &ref
        )
        guard status == noErr, let ref else { throw RegistrationError(status: status) }
        return Registration(id: id, ref: ref)
    }

    func activate(_ registration: Registration) {
        clear()
        active = registration
    }

    func discard(_ registration: Registration) {
        UnregisterEventHotKey(registration.ref)
    }

    func clear() {
        if let active { discard(active) }
        active = nil
    }

    func stop() {
        clear()
        if let eventHandler { RemoveEventHandler(eventHandler) }
        eventHandler = nil
        action = nil
    }

    private func invoke(id: UInt32) {
        if id == active?.id { action?() }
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

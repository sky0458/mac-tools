#if os(macOS)
import AppKit
import Carbon.HIToolbox
import Dispatch
import MacToolsCore

private let macToolsHotKeySignature: OSType = 0x4D41_4354

@MainActor
final class GlobalShortcutAdapter {
    enum Action: Hashable {
        case preference(ShortcutAction)
        case launcherItem(String)
    }

    struct Registration {
        let id: UInt32
        let ref: EventHotKeyRef
        let shortcut: Shortcut
    }

    struct RegistrationError: Error {
        let status: OSStatus
    }

    struct Conflict: Error {
        let title: String
    }

    private var eventHandler: EventHandlerRef?
    private var active: [Action: Registration] = [:]
    private var actionsByRegistrationID: [UInt32: Action] = [:]
    private var nextID: UInt32 = 1
    private var actions: [Action: (title: String, perform: () -> Void)] = [:]
    private var recording: (owner: ObjectIdentifier, receive: (Shortcut) -> Void)?

    func start(_ action: Action, title: String, perform: @escaping () -> Void) throws {
        actions[action] = (title, perform)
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
        guard eventHandler != nil, shortcut.isValid else {
            throw RegistrationError(status: OSStatus(eventNotHandledErr))
        }
        if let existing = active.first(where: { $0.value.shortcut.usesSameKeys(as: shortcut) }) {
            throw Conflict(title: actions[existing.key]?.title ?? localized("其他操作"))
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

    func activate(_ registration: Registration, for action: Action) {
        clear(action)
        active[action] = registration
        actionsByRegistrationID[registration.id] = action
    }

    func discard(_ registration: Registration) {
        UnregisterEventHotKey(registration.ref)
    }

    func clear(_ action: Action) {
        if let registration = active.removeValue(forKey: action) {
            actionsByRegistrationID[registration.id] = nil
            discard(registration)
        }
    }

    func stop(_ action: Action) {
        clear(action)
        actions[action] = nil
        guard actions.isEmpty else { return }
        if let eventHandler { RemoveEventHandler(eventHandler) }
        eventHandler = nil
    }

    func captureRegisteredKeys(for owner: ObjectIdentifier, receive: @escaping (Shortcut) -> Void) {
        recording = (owner, receive)
    }

    func stopCapturingRegisteredKeys(for owner: ObjectIdentifier) {
        if recording?.owner == owner { recording = nil }
    }

    private func invoke(id: UInt32) {
        guard let action = actionsByRegistrationID[id] else { return }
        if let recording, NSApp?.isActive == true, let shortcut = active[action]?.shortcut {
            recording.receive(shortcut)
        } else {
            actions[action]?.perform()
        }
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

#if os(macOS)
import AppKit
import MacToolsCore

@MainActor
final class ShortcutRecorder {
    private let shortcuts: GlobalShortcutAdapter
    private var monitor: Any?

    init(shortcuts: GlobalShortcutAdapter) { self.shortcuts = shortcuts }

    func start(_ receive: @escaping @MainActor @Sendable (Shortcut?) -> Void) -> Bool {
        stop()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            MainActor.assumeIsolated {
                self?.stop()
                receive(Self.shortcut(from: event))
            }
            return nil
        }
        if monitor != nil {
            shortcuts.captureRegisteredKeys(for: ObjectIdentifier(self)) { [weak self] shortcut in
                self?.stop()
                receive(shortcut)
            }
        }
        return monitor != nil
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        shortcuts.stopCapturingRegisteredKeys(for: ObjectIdentifier(self))
    }

    private static func shortcut(from event: NSEvent) -> Shortcut? {
        guard event.keyCode != 53 else { return nil }
        let flags = event.modifierFlags
        var modifiers: Shortcut.Modifiers = []
        if flags.contains(.control) { modifiers.insert(.control) }
        if flags.contains(.option) { modifiers.insert(.option) }
        if flags.contains(.shift) { modifiers.insert(.shift) }
        if flags.contains(.command) { modifiers.insert(.command) }
        let characters = event.charactersIgnoringModifiers?.trimmingCharacters(in: .whitespacesAndNewlines)
        let printableLabel = characters.flatMap { value in
            !value.isEmpty && value.unicodeScalars.allSatisfy { $0.properties.generalCategory != .privateUse }
                ? value.uppercased() : nil
        }
        let label = switch event.keyCode {
        case 49: "空格"
        case 48: "Tab"
        case 36: "Return"
        case 122: "F1"
        case 111: "F12"
        default: printableLabel ?? "键 \(event.keyCode)"
        }
        return Shortcut(keyCode: UInt32(event.keyCode), keyLabel: label, modifiers: modifiers)
    }
}
#endif

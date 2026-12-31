#if os(macOS)
import AppKit
import Combine
import MacToolsCore

@MainActor
final class SettingsShortcutHandler: ObservableObject {
    @Published private(set) var active: Shortcut?
    @Published private(set) var saved: Shortcut?
    @Published private(set) var proposed: Shortcut?
    @Published private(set) var recording = false
    @Published private(set) var message: String?
    private let preferences: ShortcutPreferences
    private let adapter: GlobalShortcutAdapter
    private let action: ShortcutAction
    private var monitor: Any?

    init(action: ShortcutAction, preferences: ShortcutPreferences, adapter: GlobalShortcutAdapter) {
        self.action = action
        self.preferences = preferences
        self.adapter = adapter
    }

    func start(perform: @escaping () -> Void) {
        do {
            try adapter.start(action, perform: perform)
            if let saved = try preferences.chosen(for: action) {
                self.saved = saved
                guard saved.isValid else {
                    message = "保存的快捷键不受支持，可重新录制。"
                    return
                }
                adapter.activate(try adapter.register(saved), for: action)
                active = saved
            }
        } catch {
            report(error)
        }
    }

    func beginRecording() {
        cancelRecording()
        proposed = nil
        message = nil
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            MainActor.assumeIsolated { self?.record(event) }
            return nil
        }
        recording = monitor != nil
        if !recording { message = "无法开始录制。" }
    }

    func cancelRecording() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = false
    }

    func applyProposal() {
        guard let proposed else { return }
        if active?.usesSameKeys(as: proposed) == true {
            self.proposed = nil
            message = nil
            return
        }
        do {
            let candidate = try adapter.register(proposed)
            do {
                try preferences.set(proposed, for: action)
            } catch {
                adapter.discard(candidate)
                throw error
            }
            adapter.activate(candidate, for: action)
            active = proposed
            saved = proposed
            self.proposed = nil
            message = nil
        } catch {
            report(error)
        }
    }

    func clear() {
        do {
            try preferences.set(nil, for: action)
            adapter.clear(action)
            active = nil
            saved = nil
            proposed = nil
            message = nil
        } catch {
            report(error)
        }
    }

    func stop() {
        cancelRecording()
        adapter.stop(action)
    }

    private func record(_ event: NSEvent) {
        cancelRecording()
        guard event.keyCode != 53 else { return }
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
        let candidate = Shortcut(keyCode: UInt32(event.keyCode), keyLabel: label, modifiers: modifiers)
        guard candidate.isValid else {
            message = "请按住至少一个修饰键，再按下需要注册的键。"
            return
        }
        proposed = candidate
    }

    private func report(_ error: Error) {
        if let conflict = error as? GlobalShortcutAdapter.Conflict {
            let name = conflict.action == .settings ? "打开设置" : "显示启动器"
            message = "此快捷键已用于「\(name)」。"
        } else if let registration = error as? GlobalShortcutAdapter.RegistrationError {
            let reason = registration.status == -9878 ? "快捷键已被占用" : "系统拒绝注册快捷键"
            message = "\(reason)（\(registration.status)）。当前生效的快捷键未变。"
        } else {
            message = "无法读取或保存快捷键。当前生效的快捷键未变。"
        }
    }
}
#endif

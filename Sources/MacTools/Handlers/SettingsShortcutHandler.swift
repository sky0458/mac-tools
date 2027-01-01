#if os(macOS)
import AppKit
import Combine
import MacToolsCore

@MainActor
final class SettingsShortcutHandler: ObservableObject {
    struct Prepared {
        let shortcut: Shortcut?
        fileprivate let registration: GlobalShortcutAdapter.Registration?
        fileprivate let generation: Int
    }

    @Published private(set) var active: Shortcut?
    @Published private(set) var saved: Shortcut?
    @Published private(set) var proposed: Shortcut?
    @Published private(set) var recording = false
    @Published private(set) var message: String?
    private let preferences: ShortcutPreferences
    private let adapter: GlobalShortcutAdapter
    let action: ShortcutAction
    private let recorder: ShortcutRecorder
    private var started = false
    private var generation = 0

    init(action: ShortcutAction, preferences: ShortcutPreferences, adapter: GlobalShortcutAdapter) {
        self.action = action
        self.preferences = preferences
        self.adapter = adapter
        recorder = ShortcutRecorder(shortcuts: adapter)
    }

    var title: String {
        switch action {
        case .settings: localized("打开设置")
        case .launcher: localized("显示启动器")
        case .notes: localized("便签显隐")
        case .menuBarHidden: localized("展开或收起隐藏项目")
        case .menuBarAlwaysHidden: localized("显示或收起始终隐藏项目")
        case .menuBarSearch: localized("搜索菜单栏项目")
        case .keyboardToggle: localized("切换键盘模式")
        case .keyboardRestore: localized("恢复键盘默认")
        }
    }

    func start(perform: @escaping () -> Void) {
        guard !started else { return }
        do {
            try adapter.start(.preference(action), title: title, perform: perform)
            started = true
            generation &+= 1
            saved = try preferences.chosen(for: action)
            activate(try prepare(saved))
        } catch {
            if !started { adapter.stop(.preference(action)) }
            report(error)
        }
    }

    func loadSavedWhileStopped() {
        guard !started else { return }
        do {
            saved = try preferences.chosen(for: action)
            message = nil
        } catch {
            report(error)
        }
    }

    func beginRecording() {
        cancelRecording()
        proposed = nil
        message = nil
        recording = recorder.start { [weak self] candidate in self?.record(candidate) }
        if !recording { message = localized("无法开始录制。") }
    }

    func cancelRecording() {
        recorder.stop()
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
            let candidate = try prepare(proposed)
            do {
                try preferences.set(proposed, for: action)
            } catch {
                discard(candidate)
                throw error
            }
            activate(candidate)
        } catch {
            report(error)
        }
    }

    func clear() {
        do {
            try preferences.set(nil, for: action)
            activate(try prepare(nil))
        } catch {
            report(error)
        }
    }

    func prepare(_ shortcut: Shortcut?) throws -> Prepared {
        guard let shortcut else { return Prepared(shortcut: nil, registration: nil, generation: generation) }
        guard action.supports(shortcut) else { throw ShortcutPreferences.Failure.invalidShortcut }
        let registration: GlobalShortcutAdapter.Registration? = if started && active?.usesSameKeys(as: shortcut) != true {
            try adapter.register(shortcut)
        } else {
            nil
        }
        return Prepared(shortcut: shortcut, registration: registration, generation: generation)
    }

    func activate(_ prepared: Prepared) {
        guard prepared.generation == generation else {
            // A migration can finish after the module changes whether it owns a system registration.
            discard(prepared)
            if started {
                do {
                    saved = try preferences.chosen(for: action)
                    activate(try prepare(saved))
                } catch {
                    report(error)
                }
            } else {
                loadSavedWhileStopped()
            }
            return
        }
        if let registration = prepared.registration {
            adapter.activate(registration, for: .preference(action))
        } else if prepared.shortcut == nil {
            adapter.clear(.preference(action))
        }
        active = started ? prepared.shortcut : nil
        saved = prepared.shortcut
        proposed = nil
        message = nil
    }

    func discard(_ prepared: Prepared) {
        if let registration = prepared.registration { adapter.discard(registration) }
    }

    func stop() {
        cancelRecording()
        adapter.stop(.preference(action))
        started = false
        generation &+= 1
        active = nil
        proposed = nil
        message = nil
    }

    private func record(_ candidate: Shortcut?) {
        cancelRecording()
        guard let candidate else { return }
        guard candidate.isValid else {
            message = localized("请按住至少一个修饰键，再按下需要注册的键。")
            return
        }
        guard action.supports(candidate) else {
            message = localized("请选择使用 Shift 或 Control 的组合键，使两种键盘状态下均可使用。")
            return
        }
        proposed = candidate
    }

    private func report(_ error: Error) {
        if let failure = error as? ShortcutPreferences.Failure, case .invalidShortcut = failure {
            message = localized("保存的快捷键不受支持，可重新录制。")
        } else if let conflict = error as? GlobalShortcutAdapter.Conflict {
            message = localized("此快捷键已用于「%@」。", conflict.title)
        } else if let registration = error as? GlobalShortcutAdapter.RegistrationError {
            let reason = registration.status == -9878 ? localized("快捷键已被占用") : localized("系统拒绝注册快捷键")
            message = localized("%@（%@）。当前生效的快捷键未变。", reason, registration.status.formatted(.number.grouping(.never)))
        } else {
            message = localized("无法读取或保存快捷键。当前生效的快捷键未变。")
        }
    }
}
#endif

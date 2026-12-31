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
    let action: ShortcutAction
    private let recorder: ShortcutRecorder

    init(action: ShortcutAction, preferences: ShortcutPreferences, adapter: GlobalShortcutAdapter) {
        self.action = action
        self.preferences = preferences
        self.adapter = adapter
        recorder = ShortcutRecorder(shortcuts: adapter)
    }

    var title: String {
        switch action {
        case .settings: "打开设置"
        case .launcher: "显示启动器"
        case .notes: "便签显隐"
        case .menuBarHidden: "展开或收起隐藏项目"
        case .menuBarAlwaysHidden: "显示或收起始终隐藏项目"
        case .menuBarSearch: "搜索菜单栏项目"
        }
    }

    func start(perform: @escaping () -> Void) {
        do {
            try adapter.start(.preference(action), title: title, perform: perform)
            if let saved = try preferences.chosen(for: action) {
                self.saved = saved
                guard saved.isValid else {
                    message = "保存的快捷键不受支持，可重新录制。"
                    return
                }
                adapter.activate(try adapter.register(saved), for: .preference(action))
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
        recording = recorder.start { [weak self] candidate in self?.record(candidate) }
        if !recording { message = "无法开始录制。" }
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
            let candidate = try adapter.register(proposed)
            do {
                try preferences.set(proposed, for: action)
            } catch {
                adapter.discard(candidate)
                throw error
            }
            adapter.activate(candidate, for: .preference(action))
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
            adapter.clear(.preference(action))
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
        adapter.stop(.preference(action))
    }

    private func record(_ candidate: Shortcut?) {
        cancelRecording()
        guard let candidate else { return }
        guard candidate.isValid else {
            message = "请按住至少一个修饰键，再按下需要注册的键。"
            return
        }
        proposed = candidate
    }

    private func report(_ error: Error) {
        if let conflict = error as? GlobalShortcutAdapter.Conflict {
            message = "此快捷键已用于「\(conflict.title)」。"
        } else if let registration = error as? GlobalShortcutAdapter.RegistrationError {
            let reason = registration.status == -9878 ? "快捷键已被占用" : "系统拒绝注册快捷键"
            message = "\(reason)（\(registration.status)）。当前生效的快捷键未变。"
        } else {
            message = "无法读取或保存快捷键。当前生效的快捷键未变。"
        }
    }
}
#endif

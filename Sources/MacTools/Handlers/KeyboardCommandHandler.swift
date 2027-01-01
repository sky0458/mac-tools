#if os(macOS)
import Combine
import Foundation
import MacToolsCore

/// Coordinates mode entry and the keyboard-only recovery action.
@MainActor
final class KeyboardCommandHandler: ObservableObject {
    @Published private(set) var preferences = KeyboardPreferences()
    @Published private(set) var problem: String?
    private let repository: SettingsRepository?
    private let local: LocalKeyboardHandler
    private let remote: RemoteKeyboardHandler
    private var transition: Task<Void, Never>?
    private var migrating = false

    init(repository: SettingsRepository?, local: LocalKeyboardHandler, remote: RemoteKeyboardHandler) {
        self.repository = repository
        self.local = local
        self.remote = remote
    }

    func reload() {
        do {
            preferences = try repository?.read().keyboard ?? KeyboardPreferences()
            local.updatePreferences(preferences)
        } catch {
            problem = localized("无法读取键盘设置。")
        }
    }

    func update(_ change: (inout KeyboardPreferences) -> Void) {
        guard let repository else { return }
        do {
            let saved = try repository.update { root in
                var next = root.keyboard ?? KeyboardPreferences()
                change(&next)
                root.keyboard = next
            }
            preferences = saved.keyboard ?? KeyboardPreferences()
            local.updatePreferences(preferences)
            problem = nil
        } catch {
            problem = localized("无法保存键盘设置。请稍后重试。")
        }
    }

    func toggle() {
        guard transition == nil, !migrating else { return }
        problem = nil
        if remote.active {
            switchRemoteAfterRelease(start: false)
            return
        }
        switch local.mappingState {
        case .active, .needsRecovery:
            local.restore()
            return
        case .applying, .restoring:
            return
        case .ready:
            break
        }
        switch preferences.shortcutTarget {
        case .local:
            guard local.canApply else {
                problem = localized("请在「键盘」选择已授权的外接设备和交换方向。")
                return
            }
            local.apply()
        case .remote:
            guard remote.sessionAvailable else {
                problem = localized("当前会话已暂停。")
                return
            }
            switchRemoteAfterRelease(start: true)
        }
    }

    func restoreDefault() {
        cancelTransition()
        remote.stop()
        if local.hasMappingWork { local.restore() }
        problem = nil
    }

    func cancelTransition() { transition?.cancel() }

    func reserveForMigration() -> Bool {
        guard !migrating, !local.hasMappingWork, !remote.active, transition == nil else { return false }
        migrating = true
        return true
    }

    func finishMigration(reload committed: Bool, reselectDevice: Bool) {
        if committed {
            reload()
            if reselectDevice { local.clearSelectionAfterImport() }
        }
        migrating = false
    }

    private func switchRemoteAfterRelease(start: Bool) {
        transition = Task { [weak self] in
            guard let self else { return }
            defer { self.transition = nil }
            let clock = ContinuousClock()
            let deadline = clock.now.advanced(by: .seconds(2))
            while !RemoteKeyboardProcessor.modifiersReleased(), clock.now < deadline {
                do { try await Task.sleep(for: .milliseconds(30)) } catch { return }
            }
            guard !Task.isCancelled else { return }
            guard RemoteKeyboardProcessor.modifiersReleased() else {
                self.problem = localized("请松开修饰键后重试。")
                return
            }
            if start {
                guard self.preferences.shortcutTarget == .remote, !self.local.hasMappingWork else { return }
                self.remote.start()
            } else {
                self.remote.stop()
            }
        }
    }
}
#endif

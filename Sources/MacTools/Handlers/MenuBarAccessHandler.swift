#if os(macOS)
import Combine
import Foundation
import MacToolsCore

@MainActor
final class MenuBarAccessHandler: ObservableObject {
    @Published private(set) var settings = SavedSettings()
    @Published private(set) var authorized = false
    @Published private(set) var problem: String?
    @Published private var running = false
    private var settingsLoaded = false
    private var recoveryNeeded = false
    private let preferences: MenuBarPreferences
    private let accessibility = AccessibilityAdapter()
    private let onEnablementChanged: (Bool) -> Void
    private let onCollapseChanged: () -> Void

    init(onEnablementChanged: @escaping (Bool) -> Void, onCollapseChanged: @escaping () -> Void) {
        preferences = MenuBarPreferences(repository: SettingsFile.repository())
        self.onEnablementChanged = onEnablementChanged
        self.onCollapseChanged = onCollapseChanged
    }

    var status: ModuleStatus {
        ModuleStatus(enabled: settings.menuBarEnabled, authorized: authorized,
                     runtime: recoveryNeeded ? .needsAttention : (running ? .running : .idle))
    }

    var statusItemClickAction: StatusItemClickAction { MenuBarPreferences.statusItemClickAction(for: settings) }

    func refresh() {
        authorized = accessibility.granted
        guard !settingsLoaded else { return }
        do {
            let wasEnabled = settings.menuBarEnabled
            settings = try preferences.load()
            settingsLoaded = true
            recoveryNeeded = false
            problem = nil
            if wasEnabled != settings.menuBarEnabled { onEnablementChanged(settings.menuBarEnabled) }
        } catch {
            recoveryNeeded = true
            problem = localized("无法读取保存的设置。现有设置已保留。")
        }
    }

    func showShelvingState(_ active: Bool) {
        running = active
    }

    func reloadAfterMigration() {
        settingsLoaded = false
        refresh()
        onCollapseChanged()
    }

    func setEnabled(_ enabled: Bool) {
        if update(.enabled(enabled)) { onEnablementChanged(settings.menuBarEnabled) }
    }

    func setAutoCollapse(_ enabled: Bool) {
        if update(.automaticCollapse(enabled)) { onCollapseChanged() }
    }

    func setCollapseDelay(_ delay: Int) {
        if update(.collapseDelay(delay)) { onCollapseChanged() }
    }

    func setStatusItemClickAction(_ action: StatusItemClickAction) {
        _ = update(.statusItemClick(action))
    }

    private func update(_ edit: MenuBarPreferences.Edit) -> Bool {
        refresh()
        guard settingsLoaded else { return false }
        do {
            settings = try preferences.change(edit)
            recoveryNeeded = false
            problem = nil
            return true
        } catch {
            recoveryNeeded = true
            problem = localized("无法保存菜单栏设置。")
            return false
        }
    }

    func openPrivacySettings() {
        if !accessibility.openPrivacySettings() {
            problem = localized("无法打开系统设置。可手动前往「隐私与安全性 → 辅助功能」。")
        }
    }
}
#endif

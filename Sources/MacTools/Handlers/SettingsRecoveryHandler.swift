#if os(macOS)
import Combine
import MacToolsCore

@MainActor
final class SettingsRecoveryHandler: ObservableObject {
    private let recovery: SettingsRecovery
    @Published private(set) var status: SettingsRecovery.Status = .readable
    @Published private(set) var message: String?

    init(recovery: SettingsRecovery) { self.recovery = recovery }

    func refresh() { status = recovery.status() }

    func restore() {
        guard status == .backupAvailable else { return }
        do {
            try recovery.restore()
            message = localized("设置已恢复。请重新打开 MacTools 以应用。")
        } catch {
            message = localized("无法恢复设置。请检查可用空间和数据目录权限。")
        }
        refresh()
    }
}
#endif

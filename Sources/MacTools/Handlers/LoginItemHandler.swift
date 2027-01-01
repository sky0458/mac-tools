#if os(macOS)
import Combine

@MainActor
final class LoginItemHandler: ObservableObject {
    @Published private var status: LoginItemAdapter.Status = .unknown
    @Published private(set) var problem: String?
    private let adapter = LoginItemAdapter()

    init() {
        refresh()
    }

    var statusText: String {
        switch status {
        case .notRegistered: localized("已关闭")
        case .enabled: localized("已启用")
        case .requiresApproval: localized("需要在系统设置中允许")
        case .notFound: localized("系统未找到此应用的登录项")
        case .unknown: localized("系统状态未知")
        }
    }

    var isRegistered: Bool { status == .enabled || needsApproval }
    var needsApproval: Bool { status == .requiresApproval }
    var canChange: Bool { status != .notFound && status != .unknown }

    func refresh() {
        status = adapter.status
        problem = nil
    }

    func setRegistered(_ registered: Bool) {
        refresh()
        guard canChange, registered != isRegistered else { return }

        do {
            try adapter.setRegistered(registered)
        } catch {
            problem = registered
                ? localized("无法启用登录项。请检查系统设置中的登录项后重试。")
                : localized("无法取消注册。请在系统设置中检查并关闭登录项。")
        }
        // The registration call may leave the item waiting for user approval.
        status = adapter.status
    }

    func openSettings() {
        adapter.openSettings()
    }
}
#endif

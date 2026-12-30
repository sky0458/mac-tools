#if os(macOS)
import ServiceManagement

@MainActor
struct LoginItemAdapter {
    enum Status: Equatable {
        case notRegistered
        case enabled
        case requiresApproval
        case notFound
        case unknown
    }

    private let service = SMAppService.mainApp

    var status: Status {
        switch service.status {
        case .notRegistered: .notRegistered
        case .enabled: .enabled
        case .requiresApproval: .requiresApproval
        case .notFound: .notFound
        @unknown default: .unknown
        }
    }

    func setRegistered(_ registered: Bool) throws {
        if registered {
            try service.register()
        } else {
            try service.unregister()
        }
    }

    func openSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}
#endif

/// The launcher can invoke only these built-in system actions.
public enum LauncherSystemAction: String, Codable, CaseIterable, Hashable, Sendable {
    case sleep
    case sleepDisplay
    case restart
    case shutDown
    case logOut
    case emptyTrash

    public var requiresConfirmation: Bool {
        switch self {
        case .sleep, .sleepDisplay: false
        case .restart, .shutDown, .logOut, .emptyTrash: true
        }
    }

    public var requiresAutomation: Bool { requiresConfirmation }

    public func mayRun(reviewed: Bool, confirmed: Bool) -> Bool {
        reviewed && (!requiresConfirmation || confirmed)
    }
}

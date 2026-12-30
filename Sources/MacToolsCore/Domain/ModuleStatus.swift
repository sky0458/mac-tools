public enum ModuleRuntime: Equatable, Sendable {
    case idle
    case running
    case paused
    case needsAttention
}

public enum ModuleStatus: Equatable, Sendable {
    case off
    case waitingForPermission
    case ready
    case running
    case paused
    case needsAttention

    public init(enabled: Bool, authorized: Bool, runtime: ModuleRuntime) {
        if runtime == .needsAttention {
            self = .needsAttention
        } else if !enabled {
            self = .off
        } else if !authorized {
            self = .waitingForPermission
        } else {
            switch runtime {
            case .idle: self = .ready
            case .running: self = .running
            case .paused: self = .paused
            case .needsAttention: self = .needsAttention
            }
        }
    }
}

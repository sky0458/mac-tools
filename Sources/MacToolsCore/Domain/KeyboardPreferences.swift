/// The mode the user wants the keyboard toggle to activate when both modes are idle.
public enum KeyboardShortcutTarget: String, CaseIterable, Codable, Hashable, Sendable {
    case local, remote
}

/// Saved keyboard choices. The running mode and bound HID service are session state.
public struct KeyboardPreferences: Codable, Equatable, Sendable {
    public var shortcutTarget: KeyboardShortcutTarget
    public var swapLeft: Bool
    public var swapRight: Bool
    public var requiresLegacyRecovery: Bool?

    public init(shortcutTarget: KeyboardShortcutTarget = .local, swapLeft: Bool = true, swapRight: Bool = false,
                requiresLegacyRecovery: Bool? = nil) {
        self.shortcutTarget = shortcutTarget
        self.swapLeft = swapLeft
        self.swapRight = swapRight
        self.requiresLegacyRecovery = requiresLegacyRecovery
    }
}

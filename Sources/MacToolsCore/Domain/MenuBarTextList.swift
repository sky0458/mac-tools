import Foundation

/// One menu bar window observed in the current session.
public struct MenuBarTextItem: Equatable, Sendable, Identifiable {
    public let id: UInt32
    public let pid: Int32
    public let bundleID: String?
    public let displayID: UInt32
    public let minX: Double
    public let ownerStartedAt: Date?
    public let accessibilityFrame: CGRect?
    public let isInputSourceMenu: Bool

    private let appName: String?
    fileprivate let title: String?

    public init(
        id: UInt32, pid: Int32, appName: String?, title: String?, bundleID: String?,
        displayID: UInt32, minX: Double, ownerStartedAt: Date? = nil, accessibilityFrame: CGRect? = nil,
        isInputSourceMenu: Bool = false
    ) {
        self.id = id
        self.pid = pid
        self.appName = Self.displayLabel(appName)
        self.title = title
        self.bundleID = bundleID
        self.displayID = displayID
        self.minX = minX
        self.ownerStartedAt = ownerStartedAt
        self.accessibilityFrame = accessibilityFrame
        self.isInputSourceMenu = isInputSourceMenu || Self.isInputSourceMenuOwner(bundleID)
    }

    public var name: String {
        lockedItemName ?? Self.displayLabel(title) ?? appName ?? "未知状态项"
    }

    public var applicationName: String {
        appName ?? "未知应用"
    }

    /// The observed window title, when macOS exposes it for this status item.
    public var observedTitle: String? { Self.displayLabel(title) }

    /// Checks a search result against a fresh observation before activating it.
    public func matchesVisibleActivation(_ current: Self) -> Bool {
        guard pid == current.pid, displayID == current.displayID, bundleID == current.bundleID,
              ownerStartedAt != nil, ownerStartedAt == current.ownerStartedAt else { return false }
        if let accessibilityFrame { return accessibilityFrame == current.accessibilityFrame }
        return current.accessibilityFrame == nil && bundleID != nil && id == current.id
    }

    /// A false value leaves movement unverified.
    public var isKnownLocked: Bool {
        lockedItemName != nil
    }

    /// The TextInputMenuAgent owns the system input source indicator on versions that expose its owner directly.
    public static func isInputSourceMenuOwner(_ bundleID: String?) -> Bool {
        bundleID?.caseInsensitiveCompare("com.apple.TextInputMenuAgent") == .orderedSame
    }

    private var lockedItemName: String? {
        if isInputSourceMenu { return "输入法菜单" }
        return switch (bundleID, title) {
        case ("com.apple.controlcenter", "Clock"), ("com.apple.MenuBarAgent", "Clock"): "时钟"
        case ("com.apple.controlcenter", "BentoBox"), ("com.apple.MenuBarAgent", "BentoBox"): "控制中心"
        case ("com.apple.systemuiserver", "Siri"): "Siri"
        default: nil
        }
    }

    private static func displayLabel(_ text: String?) -> String? {
        let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }
}

public enum MenuBarTextList {
    /// Keeps the first observation for each window before searching and sorting.
    public static func visibleItems(_ candidates: [MenuBarTextItem], matching query: String) -> [MenuBarTextItem] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        var seen = Set<UInt32>()
        return candidates.filter { item in
            guard seen.insert(item.id).inserted else { return false }
            return term.isEmpty
                || item.name.range(of: term, options: options, locale: .current) != nil
                || item.applicationName.range(of: term, options: options, locale: .current) != nil
                || item.title?.range(of: term, options: options, locale: .current) != nil
        }.sorted { lhs, rhs in
            let lhsX = lhs.minX.isFinite ? lhs.minX : Double.infinity
            let rhsX = rhs.minX.isFinite ? rhs.minX : Double.infinity
            return (lhs.displayID, lhsX, lhs.id) < (rhs.displayID, rhsX, rhs.id)
        }
    }
}

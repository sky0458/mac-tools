import Foundation

/// Reviews legacy status-item hints against visible windows without turning preferences into move requests.
public enum IceLayoutReview {
    public struct Hint: Equatable, Sendable, Identifiable {
        public var id: String { name }
        public let name: String
        public let control: MenuBarSectionLayout.Section?
        public let ambiguous: Bool
    }

    public enum Match: Equatable, Sendable {
        case iceControl(MenuBarSectionLayout.Section)
        case iceItem
        case candidate(application: String)
        case systemItem
        case ambiguous
        case missing
    }

    public struct Row: Equatable, Sendable, Identifiable {
        public var id: String { hint.id }
        public let hint: Hint
        public let match: Match
    }

    public static func compare(_ hints: [Hint], with inventory: [MenuBarTextItem]) -> [Row] {
        var seen = Set<UInt32>()
        var named: [String: [MenuBarTextItem]] = [:]
        for item in inventory where seen.insert(item.id).inserted {
            if let label = item.observedTitle { named[label, default: []].append(item) }
        }
        return hints.map { hint in
            let candidates = named[hint.name] ?? []
            let match: Match
            if hint.ambiguous {
                match = .ambiguous
            } else if let control = hint.control {
                match = .iceControl(control)
            } else if candidates.count > 1 {
                match = .ambiguous
            } else if let item = candidates.first {
                if item.isKnownLocked {
                    match = .systemItem
                } else if item.bundleID == "com.jordanbaird.Ice", item.ownerStartedAt != nil {
                    match = .iceItem
                } else {
                    match = .candidate(application: item.applicationName)
                }
            } else {
                match = .missing
            }
            return Row(hint: hint, match: match)
        }
    }
}

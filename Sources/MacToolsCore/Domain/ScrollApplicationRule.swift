import Foundation

/// Software-generated events support a relative direction.
public enum ScrollApplicationDirection: String, Codable, Hashable, Sendable {
    case system
    case reversed

    public var reverses: Bool { self == .reversed }
}

/// Persistent choices for a verified source application.
public struct ScrollApplicationRule: Codable, Equatable, Sendable {
    public var vertical: ScrollApplicationDirection
    /// Follows the vertical choice when absent.
    public var horizontal: ScrollApplicationDirection?
    /// Keeps the original step size when absent.
    public var step: DiscreteScrollStep?
    public var alias: String?

    public init(
        vertical: ScrollApplicationDirection = .system,
        horizontal: ScrollApplicationDirection? = nil,
        step: DiscreteScrollStep? = nil,
        alias: String? = nil
    ) {
        self.vertical = vertical
        self.horizontal = horizontal
        self.step = step
        self.alias = alias
    }

    public var effectiveHorizontal: ScrollApplicationDirection { horizontal ?? vertical }
}

extension VerticalScrollSettings {
    /// Saves a rule by bundle identifier. Default rules are removed from storage.
    @discardableResult
    public mutating func setApplicationRule(_ rule: ScrollApplicationRule, for bundleIdentifier: String) -> Bool {
        guard !bundleIdentifier.isEmpty, bundleIdentifier.count <= 255,
              bundleIdentifier == bundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines) else {
            return false
        }

        var updatedRule = rule
        if let alias = rule.alias {
            let trimmed = alias.trimmingCharacters(in: .whitespacesAndNewlines)
            let limited = String(trimmed.prefix(64)).trimmingCharacters(in: .whitespacesAndNewlines)
            updatedRule.alias = limited.isEmpty ? nil : limited
        }

        var rules = applications ?? [:]
        if updatedRule == ScrollApplicationRule() {
            rules.removeValue(forKey: bundleIdentifier)
        } else {
            let savedSources = Set(rules.keys).union((applicationVariants ?? [:]).keys)
            guard savedSources.contains(bundleIdentifier) || savedSources.count < 16 else { return false }
            rules[bundleIdentifier] = updatedRule
        }
        applications = rules.isEmpty ? nil : rules
        return true
    }
}

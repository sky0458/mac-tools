import Foundation

/// A named launcher target with stable identity and searchable aliases.
public struct LauncherItem: Identifiable, Codable, Equatable, Sendable {
    public enum Target: Codable, Equatable, Sendable {
        case application(bundleIdentifier: String, location: URL? = nil)
    }

    public let id: String
    public internal(set) var name: String
    public let aliases: [String]
    public let target: Target

    public init(id: String, name: String, aliases: [String] = [], target: Target) {
        self.id = id
        self.name = name
        self.aliases = aliases
        self.target = target
    }
}

public struct LauncherCatalog: Sendable {
    private let items: [LauncherItem]

    public init(items: [LauncherItem]) { self.items = items }

    /// Matches every query term against the displayed name or an alias in catalog order.
    public func search(_ query: String) -> [LauncherItem] {
        let terms = query.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard !terms.isEmpty else { return items }
        return items.filter { item in
            terms.allSatisfy { term in
                item.name.localizedStandardContains(term)
                    || item.aliases.contains(where: { $0.localizedStandardContains(term) })
            }
        }
    }
}

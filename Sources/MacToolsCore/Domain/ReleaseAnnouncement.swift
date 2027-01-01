import Foundation

/// A release announcement from the project's published release feed.
public struct ReleaseAnnouncement: Decodable, Sendable {
    public struct Update: Equatable, Sendable {
        public let version: String
        public let page: URL
    }

    public enum Comparison: Equatable, Sendable {
        case current
        case newer(Update)
    }

    private let tag: String
    private let page: URL
    private let draft: Bool
    private let prerelease: Bool

    private enum CodingKeys: String, CodingKey {
        case tag = "tag_name"
        case page = "html_url"
        case draft, prerelease
    }

    /// Compares stable versions after validating the project's download link.
    public func compare(with installed: String) -> Comparison? {
        guard !draft, !prerelease, let current = Self.components(installed), let latest = Self.components(tag),
              page.absoluteString == "https://github.com/sky0458/mac-tools/releases/tag/\(tag)" else { return nil }
        guard current.lexicographicallyPrecedes(latest) else { return .current }
        return .newer(Update(version: latest.map(String.init).joined(separator: "."), page: page))
    }

    private static func components(_ tag: String) -> [Int]? {
        let version = tag.first == "v" ? tag.dropFirst() : tag[...]
        let parts = version.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3, parts.allSatisfy({ part in
            !part.isEmpty && (part.count == 1 || part.first != "0") && part.utf8.allSatisfy { (48...57).contains($0) }
        }) else { return nil }
        let numbers = parts.compactMap { Int($0) }
        return numbers.count == 3 ? numbers : nil
    }
}

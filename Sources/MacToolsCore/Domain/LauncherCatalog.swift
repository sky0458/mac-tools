import Foundation

/// A named launcher target with stable identity and searchable aliases.
public struct LauncherItem: Identifiable, Codable, Equatable, Sendable {
    public enum Target: Codable, Equatable, Sendable {
        public enum Kind: String, Codable, Equatable, Sendable {
            case application, file, folder, website, script, system
        }

        case application(bundleIdentifier: String, location: URL? = nil)
        case file(LauncherFileReference)
        case folder(LauncherFileReference)
        case website(URL)
        case script(LauncherScript)
        case system(action: LauncherSystemAction, reviewed: Bool)
        case needsLocation(kind: Kind, original: String?)

        public var kind: Kind {
            switch self {
            case .application: .application
            case .file: .file
            case .folder: .folder
            case .website: .website
            case .script: .script
            case .system: .system
            case .needsLocation(let kind, _): kind
            }
        }

        public var requiresLocation: Bool {
            if case .needsLocation = self { return true }
            return false
        }

        var localLocation: URL? {
            switch self {
            case .application(_, let location): location
            case .file(let reference), .folder(let reference): reference.location
            case .website, .system, .needsLocation: nil
            case .script(let script): script.reference.location
            }
        }

        /// Normalizes a website entry and limits opening to standard web protocols.
        public static func websiteAddress(_ input: String) -> URL? {
            let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            let address = trimmed.contains("://") ? trimmed : "https://\(trimmed)"
            guard let url = URL(string: address), isWebsite(url) else { return nil }
            return url
        }

        static func isWebsite(_ url: URL) -> Bool {
            guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
                  let host = url.host, !host.isEmpty else { return false }
            return true
        }
    }

    public let id: String
    public internal(set) var name: String
    public internal(set) var aliases: [String]
    public internal(set) var target: Target
    public internal(set) var shortcut: Shortcut?
    public internal(set) var customIconID: String?
    private var pinned: Bool?
    private var openCount: Int?

    public var isPinned: Bool { pinned == true }
    public var usageCount: Int { openCount ?? 0 }

    public init(
        id: String, name: String, aliases: [String] = [], target: Target, shortcut: Shortcut? = nil,
        pinned: Bool = false, usageCount: Int = 0, customIconID: String? = nil
    ) {
        self.id = id
        self.name = name
        self.aliases = aliases
        self.target = target
        self.shortcut = shortcut
        self.customIconID = customIconID
        self.pinned = pinned ? true : nil
        openCount = usageCount > 0 ? usageCount : nil
    }

    mutating func setPinned(_ value: Bool) { pinned = value ? true : nil }

    mutating func recordOpens(_ count: Int) { openCount = min(usageCount, Int.max - count) + count }
}

/// A user-selected local target and its persistent macOS bookmark, when available.
public struct LauncherFileReference: Codable, Equatable, Sendable {
    public let location: URL
    public let bookmark: Data?

    public init(location: URL, bookmark: Data?) {
        self.location = location
        self.bookmark = bookmark
    }
}

/// An explicitly chosen script. Approval is scoped to the reviewed contents.
public struct LauncherScript: Codable, Equatable, Sendable {
    public enum Language: Equatable {
        case shell, zsh, bash, appleScript, python, ruby

        public init?(pathExtension: String) {
            switch pathExtension.lowercased() {
            case "sh": self = .shell
            case "zsh", "command": self = .zsh
            case "bash": self = .bash
            case "scpt", "applescript": self = .appleScript
            case "py": self = .python
            case "rb": self = .ruby
            default: return nil
            }
        }
    }

    public let reference: LauncherFileReference
    public let reviewedDigest: String?

    public init(reference: LauncherFileReference, reviewedDigest: String? = nil) {
        self.reference = reference
        self.reviewedDigest = reviewedDigest
    }

    public func hasReviewed(_ digest: String) -> Bool {
        reviewedDigest == digest && Self.validDigest(digest)
    }

    static func validDigest(_ digest: String) -> Bool {
        digest.utf8.count == 64 && digest.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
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

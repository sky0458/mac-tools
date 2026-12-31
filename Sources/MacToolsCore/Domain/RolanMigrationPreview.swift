import CoreFoundation
import Foundation

/// A validated, ordered preview of an explicitly selected Rolan library or CSV list.
public struct RolanMigrationPreview: Equatable, Sendable {
    public enum Failure: Error, Equatable { case invalidDocument, unsupportedVersion, invalidCSV, sizeLimit }
    public enum Format: String, Sendable { case library, export, csv }
    public enum Issue: String, CaseIterable, Sendable {
        case invalidRows, duplicateIDs, limitReached, unresolvedTargets, invalidMetadata, advancedSettings
    }

    public enum Target: Equatable, Sendable {
        public enum LocalKind: String, Equatable, Sendable { case application, file, folder, script }
        case local(kind: LocalKind, path: String?, bookmark: Data?, markedUnavailable: Bool)
        case website(URL)
        case system(LauncherSystemAction)
    }

    public struct Item: Equatable, Identifiable, Sendable {
        public let id: String
        public let name: String
        public let target: Target
        public let shortcut: Shortcut?
        public let usageCount: Int
        public let customIconFile: String?
    }

    public struct Group: Equatable, Identifiable, Sendable {
        public let id: String
        public let name: String
        public let emoji: String?
        public let items: [Item]
    }

    public struct Preferences: Equatable, Sendable {
        public let hideOnClickOutside: Bool?
        public let hideAfterLaunch: Bool?
        public let searchApplicationsFolder: Bool?
        public let shortcut: ShortcutPreference?
    }

    public static let maximumBytes = 16 * 1024 * 1024
    private static let maximumItems = 1_000
    private static let maximumGroups = 128
    public let format: Format
    public let groups: [Group]
    public let preferences: Preferences?
    public let skippedRows: Int
    public let issues: [Issue]

    public var itemCount: Int { groups.reduce(0) { $0 + $1.items.count } }
    public var customIconCount: Int { groups.reduce(0) { $0 + $1.items.filter { $0.customIconFile != nil }.count } }

    /// Reads a standalone launcher settings export selected separately from the project library.
    public static func settings(_ bytes: Data) throws -> Preferences {
        guard bytes.count <= maximumBytes else { throw Failure.sizeLimit }
        guard let object = (try? JSONSerialization.jsonObject(with: bytes)) as? [String: Any] else {
            throw Failure.invalidDocument
        }
        var issues: Set<Issue> = []
        guard let preferences = readPreferences(object, issues: &issues),
              preferences.hideOnClickOutside != nil || preferences.hideAfterLaunch != nil
                || preferences.searchApplicationsFolder != nil || preferences.shortcut != nil else {
            throw Failure.invalidDocument
        }
        return preferences
    }

    public static func json(_ bytes: Data) throws -> Self {
        guard bytes.count <= maximumBytes else { throw Failure.sizeLimit }
        guard let root = (try? JSONSerialization.jsonObject(with: bytes)) as? [String: Any],
              let version = integer(root["schemaVersion"]), let source = root["groups"] as? [Any] else {
            throw Failure.invalidDocument
        }
        guard version == 1 else { throw Failure.unsupportedVersion }
        let format: Format = root["exportedAt"] != nil || root["settings"] != nil ? .export : .library
        var issues: Set<Issue> = []
        let preferences = readPreferences(root["settings"], issues: &issues)
        var groups: [Group] = []
        var groupIDs: Set<String> = []
        var itemIDs: Set<String> = []
        var skipped = 0
        if source.count > maximumGroups { issues.insert(.limitReached) }
        for value in source.prefix(maximumGroups) {
            guard let group = value as? [String: Any], let id = identifier(group["id"]),
                  let name = text(group["name"], maximum: 160), let values = group["items"] as? [Any] else {
                issues.insert(.invalidRows)
                continue
            }
            guard groupIDs.insert(id).inserted else {
                issues.insert(.duplicateIDs)
                skipped += values.count
                continue
            }
            var items: [Item] = []
            for (index, value) in values.enumerated() {
                guard itemIDs.count < maximumItems else {
                    issues.insert(.limitReached)
                    skipped += values.count - index
                    break
                }
                guard let row = value as? [String: Any], let item = jsonItem(row, issues: &issues) else {
                    skipped += 1
                    issues.insert(.invalidRows)
                    continue
                }
                guard itemIDs.insert(item.id).inserted else {
                    skipped += 1
                    issues.insert(.duplicateIDs)
                    continue
                }
                items.append(item)
            }
            groups.append(Group(id: id, name: name, emoji: text(group["emoji"], maximum: 12), items: items))
        }
        return Self(format: format, groups: groups, preferences: preferences, skippedRows: skipped,
                    issues: Issue.allCases.filter(issues.contains))
    }

    public static func csv(_ bytes: Data) throws -> Self {
        guard bytes.count <= maximumBytes else { throw Failure.sizeLimit }
        let decoded: String?
        if bytes.starts(with: [0xff, 0xfe]) || bytes.starts(with: [0xfe, 0xff]) {
            decoded = String(data: bytes, encoding: .utf16)
        } else {
            decoded = String(data: bytes, encoding: .utf8)
        }
        guard var input = decoded else { throw Failure.invalidCSV }
        if input.first == "\u{feff}" { input.removeFirst() }
        var items: [Item] = []
        var issues: Set<Issue> = []
        var skipped = 0
        var firstDataRow = true
        try RolanCSVRows.read(input) { number, values in
            if values.isEmpty || values.allSatisfy({ $0.isEmpty }) || (values.count == 1 && values[0].hasPrefix("#")) { return }
            if firstDataRow {
                firstDataRow = false
                if let headline = values.first?.lowercased(), ["name", "名称"].contains(headline) { return }
            }
            guard items.count < maximumItems else {
                issues.insert(.limitReached)
                skipped += 1
                return
            }
            guard (2...3).contains(values.count), let name = text(values[0], maximum: 160),
                  let location = text(values[values.count - 1], maximum: 4096) else {
                issues.insert(.invalidRows)
                skipped += 1
                return
            }
            let selectedKind = values.count == 3 ? values[1].lowercased() : ""
            guard let target = target(kind: selectedKind.isEmpty ? inferKind(location) : selectedKind,
                                      location: location, bookmark: nil, markedUnavailable: false, issues: &issues) else {
                issues.insert(.invalidRows)
                skipped += 1
                return
            }
            items.append(Item(id: "row-\(number)", name: name, target: target, shortcut: nil, usageCount: 0, customIconFile: nil))
        }
        let groups = items.isEmpty ? [] : [Group(id: "csv", name: "CSV 导入", emoji: nil, items: items)]
        return Self(format: .csv, groups: groups, preferences: nil, skippedRows: skipped,
                    issues: Issue.allCases.filter(issues.contains))
    }

    private static func jsonItem(_ row: [String: Any], issues: inout Set<Issue>) -> Item? {
        guard let id = identifier(row["id"]), let name = text(row["name"], maximum: 160),
              let kind = row["kind"] as? String else { return nil }
        var bookmark: Data?
        if let rawBookmark = row["bookmark"] {
            if let value = rawBookmark as? String, value.utf8.count <= 88_000 {
                bookmark = Data(base64Encoded: value).flatMap { $0.count <= 65_536 && !$0.isEmpty ? $0 : nil }
            }
            if bookmark == nil { issues.insert(.invalidMetadata) }
        }
        let location = kind == "system" ? row["systemAction"] : row["url"]
        let markedUnavailable = flag(row["isBroken"]) == true
        guard let target = target(kind: kind, location: text(location, maximum: 4096), bookmark: bookmark,
                                  markedUnavailable: markedUnavailable, issues: &issues) else { return nil }
        let shortcut = shortcut(row["hotkey"])
        if row["hotkey"] != nil, !(row["hotkey"] is NSNull), shortcut == nil { issues.insert(.invalidMetadata) }
        let icon = iconName(row["customIconFile"])
        if row["customIconFile"] != nil, !(row["customIconFile"] is NSNull), icon == nil { issues.insert(.invalidMetadata) }
        return Item(id: id, name: name, target: target, shortcut: shortcut, usageCount: max(0, integer(row["usageCount"]) ?? 0),
                    customIconFile: icon)
    }

    private static func target(kind: String, location: String?, bookmark: Data?, markedUnavailable: Bool,
                               issues: inout Set<Issue>) -> Target? {
        let local: Target.LocalKind
        switch kind {
        case "app", "application", "应用": local = .application
        case "file", "文件": local = .file
        case "folder", "目录", "文件夹": local = .folder
        case "script", "脚本": local = .script
        case "url", "website", "网址", "网页":
            return location.flatMap(LauncherItem.Target.websiteAddress).map(Target.website)
        case "system", "系统操作":
            guard let location else { return nil }
            let action = location == "displaySleep" ? LauncherSystemAction.sleepDisplay : LauncherSystemAction(rawValue: location)
            return action.map(Target.system)
        default:
            return nil
        }
        guard location != nil || bookmark != nil else { return nil }
        let needsLocation = markedUnavailable || location.flatMap(localFileURL) == nil
        if needsLocation { issues.insert(.unresolvedTargets) }
        return .local(kind: local, path: location, bookmark: bookmark, markedUnavailable: needsLocation)
    }

    /// Resolves an absolute local macOS path, leaving Windows and remote file URLs for manual rebinding.
    public static func localFileURL(_ text: String) -> URL? {
        let path: String
        if let url = URL(string: text), url.isFileURL {
            if let host = url.host, !host.isEmpty, host.lowercased() != "localhost" { return nil }
            path = url.path
        } else {
            path = text
        }
        guard path.hasPrefix("/"), !path.hasPrefix("//") else { return nil }
        if let first = path.split(separator: "/").first, first.count == 2, first.last == ":" { return nil }
        return URL(fileURLWithPath: path)
    }

    private static func inferKind(_ target: String) -> String {
        let lower = target.lowercased()
        if lower.hasPrefix("https://") || lower.hasPrefix("http://") || lower.hasPrefix("www.") { return "url" }
        if lower.hasSuffix(".app") || lower.hasSuffix(".exe") { return "app" }
        if LauncherScript.Language(pathExtension: (lower as NSString).pathExtension) != nil { return "script" }
        return lower.hasSuffix("/") || lower.hasSuffix("\\") ? "folder" : "file"
    }

    private static func readPreferences(_ value: Any?, issues: inout Set<Issue>) -> Preferences? {
        guard let value, !(value is NSNull) else { return nil }
        guard let settings = value as? [String: Any] else {
            issues.insert(.invalidMetadata)
            return nil
        }
        if ["edgeSnapEnabled", "themeID", "panelOpacity", "lockOnReveal", "snapState"].contains(where: { settings[$0] != nil }) {
            issues.insert(.advancedSettings)
        }
        let pinned = flag(settings["panelPinned"]) == true
        var preference: ShortcutPreference?
        if let value = settings["toggleHotkey"] {
            if value is NSNull { preference = .disabled }
            else if let key = shortcut(value) { preference = .assigned(key) }
            else { issues.insert(.invalidMetadata) }
        } else if ["layoutAxis", "hideAfterLaunch", "searchApplicationsFolder"].allSatisfy({ settings[$0] != nil }) {
            preference = .disabled
        }
        return Preferences(hideOnClickOutside: pinned ? false : flag(settings["hideOnClickOutside"]),
                           hideAfterLaunch: pinned ? false : flag(settings["hideAfterLaunch"]),
                           searchApplicationsFolder: flag(settings["searchApplicationsFolder"]), shortcut: preference)
    }

    private static func shortcut(_ value: Any?) -> Shortcut? {
        guard let object = value as? [String: Any], let key = integer(object["keyCode"]),
              let flags = integer(object["carbonModifiers"]), (0...127).contains(key), flags > 0,
              flags & ~(256 | 512 | 2048 | 4096) == 0 else { return nil }
        var modifiers: Shortcut.Modifiers = []
        if flags & 256 != 0 { modifiers.insert(.command) }
        if flags & 512 != 0 { modifiers.insert(.shift) }
        if flags & 2048 != 0 { modifiers.insert(.option) }
        if flags & 4096 != 0 { modifiers.insert(.control) }
        return Shortcut(keyCode: UInt32(key), keyLabel: key == 49 ? "空格" : "键\(key)", modifiers: modifiers)
    }

    private static func iconName(_ value: Any?) -> String? {
        guard let name = text(value, maximum: 180), !name.hasPrefix("."),
              !name.contains("/"), !name.contains("\\"), !name.contains(":"),
              ["png", "jpg", "jpeg", "icns", "tiff"].contains((name as NSString).pathExtension.lowercased()) else { return nil }
        return name
    }

    private static func identifier(_ value: Any?) -> String? {
        (value as? String).flatMap(UUID.init(uuidString:))?.uuidString
    }

    private static func text(_ value: Any?, maximum: Int) -> String? {
        guard let raw = value as? String else { return nil }
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.utf8.count <= maximum,
              !text.contains(where: \.isNewline), text.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
        return text
    }

    private static func integer(_ value: Any?) -> Int? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        return Int(number.stringValue) ?? Int(exactly: number.doubleValue)
    }

    private static func flag(_ value: Any?) -> Bool? {
        guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { return nil }
        return number.boolValue
    }
}

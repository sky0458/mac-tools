import CoreFoundation
import Foundation

/// A read-only proposal derived from an explicitly chosen Ice preferences export.
public struct IceMigrationPreview: Equatable, Sendable {
    public enum Failure: Error, Equatable { case invalidPreferences, unsupportedPreferences, sizeLimit }

    public enum Action: String, Codable, CaseIterable, Hashable, Sendable {
        case hidden = "ToggleHiddenSection"
        case alwaysHidden = "ToggleAlwaysHiddenSection"
        case search = "SearchMenuBarItems"

        public var destination: ShortcutAction {
            switch self {
            case .hidden: .menuBarHidden
            case .alwaysHidden: .menuBarAlwaysHidden
            case .search: .menuBarSearch
            }
        }
    }

    public enum Deferred: String, CaseIterable, Sendable {
        case bar, click, hover, scroll, advancedCollapse, appearance, additionalShortcuts, layout
    }

    public enum Issue: String, CaseIterable, Sendable {
        case unsupportedValues, adjustedInterval, damagedSections, duplicateShortcuts, ambiguousControlNames
        case layoutLimit
    }

    public static let maximumBytes = 2 * 1024 * 1024
    public let autoCollapse: Bool?
    public let delay: Int?
    public let shortcuts: [Action: ShortcutPreference]
    public let legacySectionCount: Int
    public let controlPositionCount: Int
    public let layoutHints: [IceLayoutReview.Hint]
    public let deferred: [Deferred]
    public let issues: [Issue]

    public static func inspect(_ bytes: Data) throws -> Self {
        guard bytes.count <= maximumBytes else { throw Failure.sizeLimit }
        guard let object = try? PropertyListSerialization.propertyList(from: bytes, options: [], format: nil),
              let source = object as? [String: Any] else { throw Failure.invalidPreferences }
        let featureKeys: [(String, Deferred)] = [
            ("UseIceBar", .bar), ("ShowOnClick", .click), ("ShowOnHover", .hover), ("ShowOnScroll", .scroll),
        ]
        let positionPrefix = "NSStatusItem Preferred Position "
        let recognizable = Set(["AutoRehide", "RehideStrategy", "RehideInterval", "Sections", "Hotkeys",
                              "MenuBarAppearanceConfigurationV2", "MenuBarAppearanceConfiguration"] + featureKeys.map(\.0))
        guard source.keys.contains(where: { recognizable.contains($0) || $0.hasPrefix(positionPrefix) }) else {
            throw Failure.unsupportedPreferences
        }

        var deferred = Set<Deferred>(featureKeys.compactMap { source[$0.0] == nil ? nil : $0.1 })
        var issues = Set<Issue>()
        let auto = flag(source["AutoRehide"])
        if source["AutoRehide"] != nil, auto == nil { issues.insert(.unsupportedValues) }
        if featureKeys.contains(where: { source[$0.0] != nil && flag(source[$0.0]) == nil }) {
            issues.insert(.unsupportedValues)
        }
        if let rawStrategy = source["RehideStrategy"] {
            switch number(rawStrategy) {
            case .some(1): break
            case .some(0), .some(2): deferred.insert(.advancedCollapse)
            default: issues.insert(.unsupportedValues)
            }
        }
        var delay: Int?
        if let value = source["RehideInterval"] {
            if let seconds = number(value), seconds.isFinite, seconds > 0 {
                let bounded = Int(max(2, min(30, seconds.rounded())))
                delay = bounded
                if Double(bounded) != seconds { issues.insert(.adjustedInterval) }
            } else {
                issues.insert(.unsupportedValues)
            }
        }
        if source["MenuBarAppearanceConfigurationV2"] != nil || source["MenuBarAppearanceConfiguration"] != nil {
            deferred.insert(.appearance)
        }

        var bindings: [Action: ShortcutPreference] = [:]
        let sections = readSections(source["Sections"], issues: &issues)
        for (name, action) in [("Hidden", Action.hidden), ("Always Hidden", .alwaysHidden)] {
            let matching = sections.filter { $0["name"] as? String == name }
            guard matching.count == 1, let raw = matching[0]["hotkey"] else { continue }
            if let fields = raw as? [String: Int], let key = fields["key"], let flags = fields["modifiers"],
               let shortcut = shortcut(key: key, flags: flags) {
                bindings[action] = .assigned(shortcut)
            } else {
                issues.insert(.unsupportedValues)
            }
        }
        if let current = source["Hotkeys"] {
            if let dictionary = current as? [String: Any] {
                for (name, value) in dictionary {
                    guard let action = Action(rawValue: name) else {
                        deferred.insert(.additionalShortcuts)
                        continue
                    }
                    guard let encoded = value as? Data, let binding = readBinding(encoded) else {
                        issues.insert(.unsupportedValues)
                        continue
                    }
                    bindings[action] = binding
                }
            } else {
                issues.insert(.unsupportedValues)
            }
        }
        let conflicts = repeatedKeys(in: bindings)
        if !conflicts.isEmpty {
            issues.insert(.duplicateShortcuts)
            for action in conflicts { bindings[action] = nil }
        }

        let positionKeys = source.keys.filter { $0.hasPrefix(positionPrefix) }.sorted()
        let positions = positionKeys.filter { number(source[$0])?.isFinite == true }
        if positions.count != positionKeys.count { issues.insert(.unsupportedValues) }
        let hints = layoutHints(sections: sections, positions: positions.map { String($0.dropFirst(positionPrefix.count)) },
                                issues: &issues)
        if source["Sections"] != nil || !positionKeys.isEmpty { deferred.insert(.layout) }
        return Self(autoCollapse: auto, delay: delay, shortcuts: bindings, legacySectionCount: sections.count,
                    controlPositionCount: positions.count, layoutHints: hints, deferred: Deferred.allCases.filter(deferred.contains),
                    issues: Issue.allCases.filter(issues.contains))
    }

    private static func layoutHints(
        sections: [[String: Any]], positions: [String], issues: inout Set<Issue>
    ) -> [IceLayoutReview.Hint] {
        typealias Section = MenuBarSectionLayout.Section
        let legacyNames: [String: Section] = ["Visible": .visible, "Hidden": .hidden, "Always Hidden": .alwaysHidden]
        let identifiers: [String: Section] = ["IceIcon": .visible, "SItem": .visible, "HItem": .hidden, "AHItem": .alwaysHidden]
        let controls: [(name: String, section: Section?)] = sections.compactMap { section in
            guard let control = section["controlItem"] as? [String: Any],
                  let name = layoutName(control["autosaveName"] as? String ?? control["identifier"] as? String) else { return nil }
            return (name, (section["name"] as? String).flatMap { legacyNames[$0] })
        }
        let byName = Dictionary(grouping: controls, by: \.name)
        let names = Set(byName.keys).union(positions.compactMap { layoutName($0) }).sorted()
        if names.count > 128 { issues.insert(.layoutLimit) }
        return names.prefix(128).map { name in
            let old = byName[name] ?? []
            let legacy = old.first?.section
            let current = identifiers[name]
            let ambiguous = old.count > 1 || (legacy != nil && current != nil && legacy != current)
            if ambiguous { issues.insert(.ambiguousControlNames) }
            return IceLayoutReview.Hint(name: name, control: current ?? legacy, ambiguous: ambiguous)
        }
    }

    private static func layoutName(_ raw: String?) -> String? {
        guard let name = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty, name.utf8.count <= 128,
              name.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) else { return nil }
        return name
    }

    private static func flag(_ value: Any?) -> Bool? {
        guard let input = value as? NSNumber, CFGetTypeID(input) == CFBooleanGetTypeID() else { return nil }
        return input.boolValue
    }

    private static func number(_ value: Any?) -> Double? {
        guard let input = value as? NSNumber, CFGetTypeID(input) != CFBooleanGetTypeID() else { return nil }
        return input.doubleValue
    }

    private static func readSections(_ value: Any?, issues: inout Set<Issue>) -> [[String: Any]] {
        guard let value else { return [] }
        guard let bytes = value as? Data, let decoded = try? JSONSerialization.jsonObject(with: bytes),
              let entries = decoded as? [[String: Any]], entries.count <= 128 else {
            issues.insert(.damagedSections)
            return []
        }
        return entries
    }

    private static func readBinding(_ bytes: Data) -> ShortcutPreference? {
        guard bytes.count <= 4096 else { return nil }
        do {
            guard let keys = try JSONDecoder().decode([Int]?.self, from: bytes) else { return .disabled }
            guard keys.count == 2, let shortcut = shortcut(key: keys[0], flags: keys[1]) else { return nil }
            return .assigned(shortcut)
        } catch {
            return nil
        }
    }

    private static func shortcut(key: Int, flags: Int) -> Shortcut? {
        guard (0...127).contains(key), (1...15).contains(flags) else { return nil }
        let labels = [36: "↩", 48: "Tab", 49: "空格", 53: "Esc", 122: "F1", 120: "F2", 99: "F3", 118: "F4",
                      96: "F5", 97: "F6", 98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12"]
        return Shortcut(keyCode: UInt32(key), keyLabel: labels[key] ?? "键\(key)", modifiers: .init(rawValue: UInt8(flags)))
    }

    private static func repeatedKeys(in bindings: [Action: ShortcutPreference]) -> [Action] {
        bindings.compactMap { action, preference in
            guard case .assigned(let keys) = preference else { return nil }
            let repeated = bindings.contains { other, candidate in
                guard other != action, case .assigned(let shortcut) = candidate else { return false }
                return keys.usesSameKeys(as: shortcut)
            }
            return repeated ? action : nil
        }
    }
}

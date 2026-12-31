import CoreFoundation
import Foundation
import KeyboardMappingRules

/// A preview of compatible settings in a user-selected KeySwitch export.
public struct KeySwitchMigrationPreview: Equatable, Sendable {
    public enum Failure: Error, Equatable { case invalidConfiguration, unsupportedConfiguration, sizeLimit }
    public enum Version: String, Sendable { case physicalV1, physicalV2, remoteV2 }
    public enum Issue: String, CaseIterable, Sendable {
        case unsupportedShortcut, duplicateShortcuts, advancedProfiles, remoteMapping, remotePosition, remoteReplay
    }

    public struct RemoteOptions: Equatable, Sendable {
        public enum Position: String, Sendable { case annotatedTail, sessionTail, sessionHead }
        public let supportsMapping: Bool
        public let position: Position?
        public let replay: Bool?
    }

    public struct Profile: Codable, Equatable, Identifiable, Sendable {
        public let id: UUID
        public let name: String
        public let rules: [MappingRow]

        public var supportedSides: MappingSides? {
            let left = [MappingRow(source: MappingTransaction.leftOption, destination: MappingTransaction.leftCommand),
                        MappingRow(source: MappingTransaction.leftCommand, destination: MappingTransaction.leftOption)]
            let right = [MappingRow(source: MappingTransaction.rightOption, destination: MappingTransaction.rightCommand),
                         MappingRow(source: MappingTransaction.rightCommand, destination: MappingTransaction.rightOption)]
            if MappingTransaction.sameMapping(left, rules) { return MappingSides(left: true, right: false) }
            if MappingTransaction.sameMapping(right, rules) { return MappingSides(left: false, right: true) }
            if MappingTransaction.sameMapping(left + right, rules) { return MappingSides(left: true, right: true) }
            return nil
        }
    }

    private struct PhysicalConfiguration: Decodable {
        struct Binding: Decodable {
            let id: UUID
            let profileID: UUID
        }

        struct LegacyShortcut: Decodable {
            let code: UInt32
            let modifiers: UInt32
        }

        let version: Int
        let profiles: [Profile]
        let devices: [Binding]
        let target: UUID?
        let toggleShortcut: LegacyShortcut?
        let restoreShortcut: LegacyShortcut?
    }

    private enum RemoteModifier: String, Decodable { case control, option, command }

    private struct RemoteMapping: Decodable {
        let control: RemoteModifier
        let option: RemoteModifier
        let command: RemoteModifier

        var supported: Bool { control == .control && option == .command && command == .option }
    }

    private struct RemoteShortcut: Decodable {
        let code: UInt32
        let control: Bool
    }

    public static let maximumBytes = 2 * 1024 * 1024
    private static let appleProfile = UUID(uuidString: "00000000-0000-4000-8000-000000000001")!
    public let version: Version
    public let sides: MappingSides?
    public let toggle: ShortcutPreference?
    public let restore: ShortcutPreference?
    public let profiles: [Profile]
    public let legacyDeviceCount: Int
    public let hasLegacyRecovery: Bool
    public let issues: [Issue]
    public let remote: RemoteOptions?

    public static func physicalPreferences(_ bytes: Data, hasRecovery: Bool = false) throws -> Self {
        guard bytes.count <= maximumBytes else { throw Failure.sizeLimit }
        guard let object = try? PropertyListSerialization.propertyList(from: bytes, options: [], format: nil),
              let source = object as? [String: Any] else { throw Failure.invalidConfiguration }
        guard ["left", "right", "hotkeyIndex"].contains(where: { source[$0] != nil }) else {
            throw Failure.unsupportedConfiguration
        }
        let left = try physicalFlag(source["left"]) ?? true
        let right = try physicalFlag(source["right"]) ?? true
        let keyByIndex: [UInt32] = [111, 103, 109, 101, 40, 38]
        let index = source["hotkeyIndex"].map { integer($0) } ?? 0
        var issues: [Issue] = []
        let toggle: ShortcutPreference?
        if let index, keyByIndex.indices.contains(index) {
            toggle = .assigned(shortcut(code: keyByIndex[index], modifiers: [.shift, .control]))
        } else if index == -1 {
            toggle = .disabled
        } else {
            issues.append(.unsupportedShortcut)
            toggle = nil
        }
        return Self(version: .physicalV1, sides: MappingSides(left: left, right: right), toggle: toggle, restore: nil,
                    profiles: [], legacyDeviceCount: 0, hasLegacyRecovery: hasRecovery, issues: issues, remote: nil)
    }

    public static func physicalConfiguration(_ bytes: Data, hasRecovery: Bool = false) throws -> Self {
        guard bytes.count <= maximumBytes else { throw Failure.sizeLimit }
        guard let source = try? JSONDecoder().decode(PhysicalConfiguration.self, from: bytes) else {
            throw Failure.invalidConfiguration
        }
        guard source.version == 2 else { throw Failure.unsupportedConfiguration }
        guard source.profiles.count <= 100, source.devices.count <= 200 else { throw Failure.invalidConfiguration }
        let profileIDs = Set(source.profiles.map(\.id))
        let deviceIDs = Set(source.devices.map(\.id))
        guard profileIDs.count == source.profiles.count, deviceIDs.count == source.devices.count,
              profileIDs.contains(appleProfile), source.target.map(deviceIDs.contains) != false,
              source.devices.allSatisfy({ profileIDs.contains($0.profileID) }),
              source.profiles.allSatisfy(isValidProfile) else { throw Failure.invalidConfiguration }

        var issues = Set<Issue>()
        var toggle = physicalShortcut(source.toggleShortcut, issues: &issues)
        var restore = physicalShortcut(source.restoreShortcut, issues: &issues)
        if case .assigned(let a) = toggle, case .assigned(let b) = restore, a.usesSameKeys(as: b) {
            issues.insert(.duplicateShortcuts)
            toggle = nil
            restore = nil
        }
        if source.profiles.contains(where: { $0.supportedSides == nil }) { issues.insert(.advancedProfiles) }
        let activeProfile = source.devices.first(where: { $0.id == source.target })?.profileID ?? appleProfile
        let sides = source.profiles.first(where: { $0.id == activeProfile })?.supportedSides
        return Self(version: .physicalV2, sides: sides, toggle: toggle, restore: restore, profiles: source.profiles,
                    legacyDeviceCount: source.devices.count, hasLegacyRecovery: hasRecovery,
                    issues: Issue.allCases.filter(issues.contains), remote: nil)
    }

    public static func remotePreferences(_ bytes: Data) throws -> Self {
        guard bytes.count <= maximumBytes else { throw Failure.sizeLimit }
        guard let object = try? PropertyListSerialization.propertyList(from: bytes, options: [], format: nil),
              let source = object as? [String: Any] else { throw Failure.invalidConfiguration }
        guard ["remote.mapping.v1", "remote.tap.position.v3", "remote.replay.v3", "remote.shortcut.v1",
               "remote.shortcut.disabled"].contains(where: { source[$0] != nil }) else {
            throw Failure.unsupportedConfiguration
        }

        var issues = Set<Issue>()
        let mapping = remoteValue(RemoteMapping.self, from: source["remote.mapping.v1"])
        let supportsMapping = source["remote.mapping.v1"] == nil || mapping?.supported == true
        if !supportsMapping { issues.insert(.remoteMapping) }

        let position: RemoteOptions.Position?
        if let value = source["remote.tap.position.v3"] {
            position = (value as? String).flatMap(RemoteOptions.Position.init(rawValue:))
            if position != .sessionTail { issues.insert(.remotePosition) }
        } else {
            position = .sessionTail
        }
        let replay = try? physicalFlag(source["remote.replay.v3"])
        if source["remote.replay.v3"] != nil, replay != true { issues.insert(.remoteReplay) }

        var toggle: ShortcutPreference?
        if try physicalFlag(source["remote.shortcut.disabled"]) == true {
            toggle = .disabled
        } else if let value = source["remote.shortcut.v1"] {
            let functionKeys: Set<UInt32> = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111]
            if let old = remoteValue(RemoteShortcut.self, from: value), functionKeys.contains(old.code),
               !old.control || supportsMapping || mapping?.control == .control {
                toggle = .assigned(shortcut(code: old.code, modifiers: old.control ? [.control, .shift] : .shift))
            } else {
                issues.insert(.unsupportedShortcut)
            }
        }
        let options = RemoteOptions(supportsMapping: supportsMapping, position: position, replay: replay)
        return Self(version: .remoteV2, sides: nil, toggle: toggle, restore: nil, profiles: [], legacyDeviceCount: 0,
                    hasLegacyRecovery: false, issues: Issue.allCases.filter(issues.contains), remote: options)
    }

    private static func remoteValue<Value: Decodable>(_ type: Value.Type, from value: Any?) -> Value? {
        guard let data = value as? Data, data.count <= 8192 else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private static func isValidProfile(_ profile: Profile) -> Bool {
        let allowed = Set((0xE0...0xE7).map { UInt64(0x700000000) + UInt64($0) } + [0x700000039, 0x700000029])
        let trimmed = profile.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && trimmed.count <= 80 && trimmed.rangeOfCharacter(from: .controlCharacters) == nil
            && !profile.rules.isEmpty && profile.rules.count <= allowed.count
            && Set(profile.rules.map(\.source)).count == profile.rules.count
            && profile.rules.allSatisfy { allowed.contains($0.source) && allowed.contains($0.destination) }
    }

    private static func physicalShortcut(_ source: PhysicalConfiguration.LegacyShortcut?,
                                         issues: inout Set<Issue>) -> ShortcutPreference? {
        guard let source else { return .disabled }
        guard source.code <= 127, source.modifiers == 4096 || source.modifiers == 4608 else {
            issues.insert(.unsupportedShortcut)
            return nil
        }
        let modifiers: Shortcut.Modifiers = source.modifiers == 4608 ? [.control, .shift] : .control
        return .assigned(shortcut(code: source.code, modifiers: modifiers))
    }

    private static func physicalFlag(_ value: Any?) throws -> Bool? {
        guard let value else { return nil }
        guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else {
            throw Failure.invalidConfiguration
        }
        return number.boolValue
    }

    private static func integer(_ value: Any) -> Int? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        return Int(exactly: number.doubleValue)
    }

    private static func shortcut(code: UInt32, modifiers: Shortcut.Modifiers) -> Shortcut {
        let labels = [122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8",
                      101: "F9", 109: "F10", 103: "F11", 111: "F12", 40: "K", 38: "J"]
        return Shortcut(keyCode: code, keyLabel: labels[Int(code)] ?? "键\(code)", modifiers: modifiers)
    }
}

/// Keyboard preferences and inactive profiles from a prior KeySwitch installation.
public struct KeySwitchMigrationSettings: MigratableSettings {
    public static let migrationName = "keyswitch"
    public fileprivate(set) var keyboard: KeyboardPreferences?
    public fileprivate(set) var bindings: [String: ShortcutPreference]?
    public fileprivate(set) var profiles: [KeySwitchMigrationPreview.Profile]?

    public init(_ settings: SavedSettings) {
        keyboard = settings.keyboard
        bindings = settings.keyboardShortcuts
        profiles = settings.legacyKeyboardProfiles
    }

    public func shortcut(for action: ShortcutAction) -> Shortcut? {
        action.keyboardShortcut(in: bindings)
    }

    public func installing(in settings: inout SavedSettings) {
        settings.keyboard = keyboard
        settings.keyboardShortcuts = bindings
        settings.legacyKeyboardProfiles = profiles
    }
}

public typealias KeySwitchMigrationStore = SettingsMigrationStore<KeySwitchMigrationSettings>

extension SettingsMigrationStore where Scope == KeySwitchMigrationSettings {
    public func propose(_ preview: KeySwitchMigrationPreview, id: String) throws -> Proposal {
        try propose(id: id) { scope in
            var keyboard = scope.keyboard ?? KeyboardPreferences()
            if let sides = preview.sides {
                keyboard.swapLeft = sides.left
                keyboard.swapRight = sides.right
                keyboard.shortcutTarget = .local
            }
            if preview.remote?.supportsMapping == true { keyboard.shortcutTarget = .remote }
            if preview.hasLegacyRecovery { keyboard.requiresLegacyRecovery = true }
            if keyboard != KeyboardPreferences() || scope.keyboard != nil { scope.keyboard = keyboard }
            var bindings = scope.bindings ?? [:]
            if let toggle = preview.toggle { bindings[ShortcutAction.keyboardToggle.rawValue] = toggle }
            if let restore = preview.restore { bindings[ShortcutAction.keyboardRestore.rawValue] = restore }
            scope.bindings = bindings.isEmpty ? nil : bindings
            if !preview.profiles.isEmpty { scope.profiles = preview.profiles }
        }
    }
}

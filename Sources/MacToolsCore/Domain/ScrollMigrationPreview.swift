import CoreFoundation
import Foundation

/// The preferences that can be carried over from a selected Scroll Reverser copy.
public struct ScrollMigrationPreview: Equatable, Sendable {
    public enum Failure: Error, Equatable { case invalidPreferences, unsupportedPreferences, sizeLimit }
    public enum Issue: String, CaseIterable, Sendable {
        case unsupportedValues, adjustedStep, unidentifiedSource, duplicatedSource, limitedSources
    }

    public struct LegacyRules: Equatable, Sendable {
        public let mouseVertical: ScrollDirection
        public let mouseHorizontal: ScrollDirection
        public let trackpadVertical: ScrollDirection
        public let trackpadHorizontal: ScrollDirection
        public let step: DiscreteScrollStep

        func installing(in settings: inout VerticalScrollSettings) {
            settings.mouse = mouseVertical
            settings.mouseHorizontal = mouseHorizontal
            settings.trackpad = trackpadVertical
            settings.trackpadHorizontal = trackpadHorizontal
            settings.mouseStep = step
            settings.trackpadStep = step
        }
    }

    public static let maximumBytes = 2 * 1024 * 1024
    public let legacy: LegacyRules?
    public let sources: ScrollReverserSourceRules?
    public let previouslyEnabled: Bool?
    public let issues: [Issue]

    public static func inspect(_ bytes: Data, digestSerial: (String) -> String? = { _ in nil }) throws -> Self {
        guard bytes.count <= maximumBytes else { throw Failure.sizeLimit }
        guard let object = try? PropertyListSerialization.propertyList(from: bytes, options: [], format: nil),
              let source = object as? [String: Any] else { throw Failure.invalidPreferences }
        var issues = Set<Issue>()
        func flag(_ key: String) -> Bool? {
            guard let value = source[key] else { return nil }
            guard let result = Self.boolean(value) else {
                issues.insert(.unsupportedValues)
                return nil
            }
            return result
        }
        let enabled = flag("InvertScrollingOn")
        if let raw = source["Sources"] {
            guard let rows = raw as? [String: Any] else { throw Failure.invalidPreferences }
            let rules = ScrollReverserSourceRules(rows: rows, digestSerial: digestSerial, issues: &issues)
            return Self(legacy: nil, sources: rules, previouslyEnabled: enabled, issues: Issue.allCases.filter(issues.contains))
        }
        let legacyKeys = ["ReverseX", "ReverseY", "ReverseTrackpad", "ReverseMouse", "DiscreteScrollStepSize"]
        guard legacyKeys.contains(where: { source[$0] != nil }) else { throw Failure.unsupportedPreferences }

        let horizontal = flag("ReverseX") ?? false
        let vertical = flag("ReverseY") ?? true
        let mouse = flag("ReverseMouse") ?? true
        let trackpad = flag("ReverseTrackpad") ?? true
        var step = DiscreteScrollStep(enabled: true, lines: 3, verticalOnly: true)
        if let value = source["DiscreteScrollStepSize"] {
            if let integer = integer(value) {
                step.enabled = integer > 0
                step.lines = integer > 0 ? min(30, integer) : 3
                if !(0...30).contains(integer) { issues.insert(.adjustedStep) }
            } else {
                issues.insert(.unsupportedValues)
            }
        }
        return Self(legacy: LegacyRules(
            mouseVertical: mouse && vertical ? .reversed : .system,
            mouseHorizontal: mouse && horizontal ? .reversed : .system,
            trackpadVertical: trackpad && vertical ? .reversed : .system,
            trackpadHorizontal: trackpad && horizontal ? .reversed : .system,
            step: step
        ), sources: nil, previouslyEnabled: enabled, issues: Issue.allCases.filter(issues.contains))
    }

    static func boolean(_ value: Any?) -> Bool? {
        guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { return nil }
        return number.boolValue
    }

    static func integer(_ value: Any?) -> Int? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        return Int(exactly: number.doubleValue)
    }
}

/// A complete scroll-rule configuration and its activation state.
public struct ScrollMigrationSettings: MigratableSettings {
    public static let migrationName = "scroll-reverser"
    public fileprivate(set) var value: VerticalScrollSettings?

    public init(_ settings: SavedSettings) { value = settings.verticalScroll }

    public func installing(in settings: inout SavedSettings) { settings.verticalScroll = value }
}

public typealias ScrollMigrationStore = SettingsMigrationStore<ScrollMigrationSettings>

extension SettingsMigrationStore where Scope == ScrollMigrationSettings {
    public func propose(_ preview: ScrollMigrationPreview, id: String) throws -> Proposal {
        try propose(id: id) { scope in
            var settings = scope.value ?? VerticalScrollSettings()
            if let legacy = preview.legacy {
                legacy.installing(in: &settings)
            } else if let sources = preview.sources {
                guard sources.installing(in: &settings) > 0 else { return }
            }
            settings.enabled = false
            scope.value = settings
        }
    }
}

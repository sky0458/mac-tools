import Foundation

/// Recognized Scroll Reverser 2.x source rows after matching their saved identity format.
public struct ScrollReverserSourceRules: Equatable, Sendable {
    private enum Target: Hashable {
        case device(String), application(String)
    }

    private struct Entry: Hashable {
        let target: Target
        let continuous: Bool
    }

    private var devices: [String: ScrollSourceVariants<ScrollDeviceRule>] = [:]
    private var applications: [String: ScrollSourceVariants<ScrollApplicationRule>] = [:]
    public let rowCount: Int
    public var deviceCount: Int { devices.count }
    public var applicationCount: Int { applications.count }

    init(rows: [String: Any], digestSerial: (String) -> String?, issues: inout Set<ScrollMigrationPreview.Issue>) {
        rowCount = rows.count
        if rows.count > 256 { issues.insert(.limitedSources) }
        var seen: Set<Entry> = []
        for key in rows.keys.sorted().prefix(256) {
            guard let row = rows[key] as? [String: Any], let kind = ScrollMigrationPreview.integer(row["Kind"]),
                  let category = ScrollMigrationPreview.integer(row["Category"]),
                  let separator = key.lastIndex(of: "#") else {
                issues.insert(.unsupportedValues)
                continue
            }
            let continuous: Bool
            switch key[key.index(after: separator)...] {
            case "continuous": continuous = true
            case "discrete": continuous = false
            default:
                issues.insert(.unsupportedValues)
                continue
            }
            if let value = row["Continuous"], ScrollMigrationPreview.boolean(value) != continuous {
                issues.insert(.unsupportedValues)
                continue
            }
            let fields = key[..<separator].split(separator: "|", omittingEmptySubsequences: false).map(Self.unescape)
            let target: Target
            if kind == 0, let id = Self.deviceKey(fields, category: category, digestSerial: digestSerial) {
                target = .device(id)
            } else if kind == 3, category == 2, fields.count == 2, fields[0] == "app",
                      Self.isBundleIdentifier(fields[1]) {
                target = .application(fields[1])
            } else {
                issues.insert(.unidentifiedSource)
                continue
            }

            let candidate = Entry(target: target, continuous: continuous)
            guard seen.insert(candidate).inserted else {
                issues.insert(.duplicatedSource)
                switch target {
                case .device(let key): devices[key]?[continuous] = nil
                case .application(let key): applications[key]?[continuous] = nil
                }
                continue
            }
            guard let vertical = Self.direction(row["VerticalMode"]), let horizontal = Self.horizontal(row) else {
                issues.insert(.unsupportedValues)
                continue
            }
            let step = Self.step(row, continuous: continuous, issues: &issues)
            let alias = Self.label(row["CustomName"])
            switch target {
            case .device(let key):
                devices[key, default: .init()][continuous] = ScrollDeviceRule(
                    vertical: vertical, horizontal: horizontal, step: step, alias: alias,
                    reportedName: Self.label(row["ReportedName"])
                )
            case .application(let key):
                guard vertical == .system || vertical == .reversed else {
                    issues.insert(.unsupportedValues)
                    continue
                }
                let horizontalDirection: ScrollApplicationDirection? = switch horizontal {
                case .followVertical: nil
                case .reversed: .reversed
                default: .system
                }
                applications[key, default: .init()][continuous] = ScrollApplicationRule(
                    vertical: vertical == .reversed ? .reversed : .system, horizontal: horizontalDirection,
                    step: step, alias: alias
                )
            }
        }
        devices = devices.filter { $0.value.continuous != nil || $0.value.discrete != nil }
        applications = applications.filter { $0.value.continuous != nil || $0.value.discrete != nil }
    }

    /// Counts recognized sources that fit alongside existing source rules.
    public func installableCount(in settings: VerticalScrollSettings) -> Int {
        var preview = settings
        return installing(in: &preview)
    }

    @discardableResult
    func installing(in settings: inout VerticalScrollSettings) -> Int {
        var imported = 0
        var deviceVariants = settings.deviceVariants ?? [:]
        var occupiedDevices = Set((settings.devices ?? [:]).keys).union(deviceVariants.keys)
        for id in devices.keys.sorted() where occupiedDevices.contains(id) || occupiedDevices.count < 16 {
            guard let rules = devices[id] else { continue }
            var variants = deviceVariants[id] ?? .init()
            if let rule = rules.discrete { variants.discrete = rule }
            if let rule = rules.continuous { variants.continuous = rule }
            deviceVariants[id] = variants
            occupiedDevices.insert(id)
            imported += 1
        }
        var applicationVariants = settings.applicationVariants ?? [:]
        var occupiedApplications = Set((settings.applications ?? [:]).keys).union(applicationVariants.keys)
        for id in applications.keys.sorted() where occupiedApplications.contains(id) || occupiedApplications.count < 16 {
            guard let rules = applications[id] else { continue }
            var variants = applicationVariants[id] ?? .init()
            if let rule = rules.discrete { variants.discrete = rule }
            if let rule = rules.continuous { variants.continuous = rule }
            applicationVariants[id] = variants
            occupiedApplications.insert(id)
            imported += 1
        }
        settings.deviceVariants = deviceVariants.isEmpty ? nil : deviceVariants
        settings.applicationVariants = applicationVariants.isEmpty ? nil : applicationVariants
        return imported
    }

    private static func direction(_ value: Any?) -> ScrollDirection? {
        guard let value else { return .system }
        switch ScrollMigrationPreview.integer(value) {
        case 0: return .system
        case 1: return .natural
        case 2: return .traditional
        case 3: return .reversed
        default: return nil
        }
    }

    private static func horizontal(_ row: [String: Any]) -> ScrollDeviceHorizontalDirection? {
        if let value = row["HorizontalMode"] {
            switch ScrollMigrationPreview.integer(value) {
            case 0: return .system
            case 3: return .reversed
            case 4: return .followVertical
            case 1, 2:
                let naturalSeen = ScrollMigrationPreview.boolean(row["SeenNatural"]) == true
                let classicSeen = ScrollMigrationPreview.boolean(row["SeenClassic"]) == true
                let natural = (naturalSeen || classicSeen)
                    ? ScrollMigrationPreview.boolean(row["LastNatural"]) ?? naturalSeen : true
                return direction(value)?.reverses(systemIsNatural: natural) == true ? .reversed : .system
            default: return nil
            }
        }
        if let value = row["HorizontalMatchesVertical"] {
            guard let follow = ScrollMigrationPreview.boolean(value) else { return nil }
            return follow ? .followVertical : .system
        }
        return .system
    }

    private static func step(_ row: [String: Any], continuous: Bool,
                             issues: inout Set<ScrollMigrationPreview.Issue>) -> DiscreteScrollStep? {
        guard !continuous else { return nil }
        guard let enabled = ScrollMigrationPreview.boolean(row["StepSizeEnabled"]) else {
            if row["StepSizeEnabled"] != nil { issues.insert(.unsupportedValues) }
            return DiscreteScrollStep(enabled: false, lines: 3)
        }
        guard let lines = ScrollMigrationPreview.integer(row["StepSize"]) else {
            if enabled { issues.insert(.unsupportedValues) }
            return DiscreteScrollStep(enabled: false, lines: 3)
        }
        if enabled, !(1...30).contains(lines) { issues.insert(.adjustedStep) }
        return DiscreteScrollStep(enabled: enabled, lines: min(30, max(1, lines)))
    }

    private static func deviceKey(_ fields: [String], category: Int, digestSerial: (String) -> String?) -> String? {
        guard fields.count == 4 || fields.count == 5, fields[0] == "device", (0...1).contains(category) else { return nil }
        let vendor = Int(fields[2])
        let product = Int(fields[3])
        let qualifier = fields.count == 5 ? fields[4] : ""
        var digest: String?
        if qualifier.hasPrefix("sn:") {
            let serial = qualifier.dropFirst(3).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !serial.isEmpty, serial.utf8.count <= 512, let value = digestSerial(serial) else { return nil }
            digest = value
        }
        let name = (vendor ?? 0) == 0 && (product ?? 0) == 0 && digest == nil ? qualifier : nil
        return ScrollDeviceIdentity.key(kind: category == 0 ? .trackpad : .mouse, transport: fields[1],
                                        vendorID: vendor, productID: product, serialDigest: digest, productName: name)
    }

    private static func isBundleIdentifier(_ text: String) -> Bool {
        let labels = text.split(separator: ".", omittingEmptySubsequences: false)
        return text.utf8.count <= 255 && labels.count > 1 && labels.allSatisfy { label in
            !label.isEmpty && label.utf8.allSatisfy { byte in
                (48...57).contains(byte) || (65...90).contains(byte) || (97...122).contains(byte) || byte == 45
            }
        }
    }

    private static func unescape(_ text: Substring) -> String {
        text.replacingOccurrences(of: "%23", with: "#")
            .replacingOccurrences(of: "%7C", with: "|")
            .replacingOccurrences(of: "%25", with: "%")
    }

    private static func label(_ value: Any?) -> String? {
        guard let raw = value as? String else { return nil }
        let text = String(raw.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(64))
        guard !text.isEmpty, text.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
        return text
    }
}

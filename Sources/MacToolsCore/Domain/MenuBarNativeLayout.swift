import Foundation

/// Bundle-level visibility for menu bars whose items are drawn by a system agent.
public struct MenuBarNativeLayout: Equatable, Sendable {
    public enum Readback: Equatable, Sendable {
        case verified, incomplete, hiddenItemsVisible
    }

    public enum Drag: Equatable, Sendable {
        case items(Set<String>), boundary
    }

    public struct Item: Sendable {
        public let bundle: String?
        public let frame: CGRect
        public let display: UInt32
        public let systemControl: Bool

        public init(bundle: String?, frame: CGRect, display: UInt32, systemControl: Bool) {
            self.bundle = bundle
            self.frame = frame
            self.display = display
            self.systemControl = systemControl
        }
    }

    public let sections: [String: MenuBarSectionLayout.Section]
    public let firstDividerIsLeft: Bool

    /// Rebuilds the layout from a fully exposed bar and the observed divider order.
    public init?(display: UInt32, firstDivider: CGRect, secondDivider: CGRect,
                 items: [Item], ownBundle: String) {
        guard Self.valid(firstDivider), Self.valid(secondDivider) else { return nil }
        let firstIsLeft = firstDivider.minX < secondDivider.minX
        let (always, hidden) = firstIsLeft ? (firstDivider, secondDivider) : (secondDivider, firstDivider)
        guard always.maxX <= hidden.minX else { return nil }
        firstDividerIsLeft = firstIsLeft

        let bundlesOnActiveDisplay = Set(items.lazy.filter { $0.display == display }.compactMap(\.bundle))
        var sections: [String: MenuBarSectionLayout.Section] = [:]
        for item in items where !item.systemControl && item.bundle != ownBundle {
            guard Self.valid(item.frame), let bundle = item.bundle, !bundle.isEmpty else { return nil }
            if item.display != display, bundlesOnActiveDisplay.contains(bundle) { continue }
            let section: MenuBarSectionLayout.Section
            if item.display != display || item.frame.midX >= hidden.midX {
                section = .visible
            } else if item.frame.midX < always.midX {
                section = .alwaysHidden
            } else {
                section = .hidden
            }
            // The OS hides by bundle. One sibling on the visible side keeps the bundle visible.
            if sections[bundle].map({ $0.rawValue > section.rawValue }) ?? true { sections[bundle] = section }
        }
        self.sections = sections
    }

    private init(sections: [String: MenuBarSectionLayout.Section], firstDividerIsLeft: Bool) {
        self.sections = sections
        self.firstDividerIsLeft = firstDividerIsLeft
    }

    /// A restored marker can land among existing icons. Only a deliberate crossing changes a remembered assignment.
    public func retaining(_ saved: [String: MenuBarSectionLayout.Section],
                          previous: Self? = nil, drag: Drag? = nil) -> Self {
        var assignments = saved
        for (bundle, section) in sections {
            let dragged: Bool
            switch drag {
            case .boundary: dragged = true
            case .items(let bundles): dragged = bundles.contains(bundle)
            case nil: dragged = false
            }
            if dragged, let former = previous?.section(for: bundle), former != section {
                assignments[bundle] = section
            } else if assignments[bundle] == nil {
                assignments[bundle] = section == .alwaysHidden ? .hidden : section
            }
        }
        return Self(sections: assignments, firstDividerIsLeft: firstDividerIsLeft)
    }

    /// Assigns an identified app directly from the menu bar list.
    public func assigning(_ section: MenuBarSectionLayout.Section, to bundle: String) -> Self {
        var assignments = sections
        assignments[bundle] = section
        return Self(sections: assignments, firstDividerIsLeft: firstDividerIsLeft)
    }

    public func section(for bundle: String?) -> MenuBarSectionLayout.Section? {
        bundle.flatMap { sections[$0] }
    }

    public func hiddenBundles(for exposure: MenuBarExposure) -> Set<String> {
        Set(sections.compactMap { bundle, section in exposure.shows(section) ? nil : bundle })
    }

    /// Keeps unrelated and newly observed running bundles eligible for display.
    public func allowedBundles(for exposure: MenuBarExposure, running: Set<String>, ownBundle: String) -> Set<String> {
        running.union(sections.keys).union([ownBundle]).subtracting(hiddenBundles(for: exposure))
    }

    /// Checks the requested targets on the toolbox display. Other icons may be omitted by macOS.
    public func verifies(_ exposure: MenuBarExposure, drawn: Set<String>, ownBundle: String) -> Bool {
        drawn.contains(ownBundle) && drawn.isDisjoint(with: hiddenBundles(for: exposure))
    }

    /// A missing observation can occur during reflow. Retry only when a target stays visible in two live reads.
    public func readback(_ exposure: MenuBarExposure, observations: [Set<String>], ownBundle: String) -> Readback {
        let live = observations.filter { $0.contains(ownBundle) }
        if live.contains(where: { verifies(exposure, drawn: $0, ownBundle: ownBundle) }) { return .verified }
        guard live.count == 2, !hiddenBundles(for: exposure).isDisjoint(with: live[0].intersection(live[1])) else {
            return .incomplete
        }
        return .hiddenItemsVisible
    }

    private static func valid(_ frame: CGRect) -> Bool {
        !frame.isEmpty && frame.minX.isFinite && frame.maxX.isFinite && frame.midY.isFinite
    }
}

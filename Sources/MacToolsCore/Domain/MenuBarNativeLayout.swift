import Foundation

/// Bundle-level visibility for menu bars whose items are drawn by a system agent.
public struct MenuBarNativeLayout: Equatable, Sendable {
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

    private let sections: [String: MenuBarSectionLayout.Section]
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

    public func section(for bundle: String?) -> MenuBarSectionLayout.Section? {
        bundle.flatMap { sections[$0] }
    }

    public func count(in section: MenuBarSectionLayout.Section) -> Int {
        sections.values.count { $0 == section }
    }

    public func hiddenBundles(for exposure: MenuBarExposure) -> Set<String> {
        Set(sections.compactMap { bundle, section in
            switch exposure {
            case .collapsed: return section == .visible ? nil : bundle
            case .regular: return section == .alwaysHidden ? bundle : nil
            case .all: return nil
            }
        })
    }

    /// Keeps unrelated and newly observed running bundles eligible for display.
    public func allowedBundles(for exposure: MenuBarExposure, running: Set<String>, ownBundle: String) -> Set<String> {
        running.union(sections.keys).union([ownBundle]).subtracting(hiddenBundles(for: exposure))
    }

    /// Uses a fresh read of drawn items, which excludes parked or hidden views.
    public func verifies(_ exposure: MenuBarExposure, drawn: Set<String>, ownBundle: String) -> Bool {
        let hidden = hiddenBundles(for: exposure)
        return drawn.contains(ownBundle) && drawn.isDisjoint(with: hidden)
            && Set(sections.keys).subtracting(hidden).isSubset(of: drawn)
    }

    private static func valid(_ frame: CGRect) -> Bool {
        !frame.isEmpty && frame.minX.isFinite && frame.maxX.isFinite && frame.midY.isFinite
    }
}

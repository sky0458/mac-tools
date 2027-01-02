/// The sections that should be visible after an expansion or collapse.
public enum MenuBarExposure: Equatable, Sendable {
    case collapsed
    case regular
    case all

    /// An ordinary click expands the hidden items or collapses the expanded bar.
    public var ordinaryToggleTarget: Self { self == .collapsed ? .regular : .collapsed }

    /// The visible section is always shown. The two hidden sections have separate reveal levels.
    public func shows(_ section: MenuBarSectionLayout.Section) -> Bool {
        switch section {
        case .visible: true
        case .hidden: self != .collapsed
        case .alwaysHidden: self == .all
        }
    }
}

/// An observed arrangement of menu bar windows around two owned dividers.
public struct MenuBarSectionLayout: Equatable, Sendable {
    public enum Section: Int, CaseIterable, Codable, Equatable, Sendable { case visible, hidden, alwaysHidden }

    private let dividerIDs: Set<UInt32>
    private let controlPID: Int32
    private let alwaysHidden: [UInt32: Int32]
    private let hidden: [UInt32: Int32]
    private let right: [UInt32: Int32]
    private let originalMembership: Set<UInt32>
    public let leftDividerID: UInt32
    public let orderedItems: [UInt32]

    public var alwaysHiddenCount: Int { alwaysHidden.count }
    public var hiddenCount: Int { hidden.count }
    public var visibleCount: Int { right.count }

    /// Captures a fully exposed layout. Only manageable items may lie to the left of the right divider.
    public init?(
        firstDivider: MenuBarPosition, secondDivider: MenuBarPosition, entrance: MenuBarPosition,
        visible: [MenuBarPosition], membership: Set<UInt32>, manageable: Set<UInt32>
    ) {
        let (always, hidden) = firstDivider.minX < secondDivider.minX
            ? (firstDivider, secondDivider) : (secondDivider, firstDivider)
        guard Set([always.id, hidden.id, entrance.id]).count == 3,
              always.pid == hidden.pid, hidden.pid == entrance.pid,
              let positions = Self.positionsByID(visible, membership: membership),
              positions[always.id] == always, positions[hidden.id] == hidden,
              positions[entrance.id] == entrance,
              always.maxX <= hidden.minX, hidden.maxX <= entrance.minX else { return nil }

        let ordered = visible.sorted { $0.minX < $1.minX }
        var previousMaxX = -Double.infinity
        var alwaysHiddenMembers: [UInt32: Int32] = [:]
        var hiddenMembers: [UInt32: Int32] = [:]
        var rightMembers: [UInt32: Int32] = [:]
        for item in ordered {
            guard item.minX >= previousMaxX else { return nil }
            previousMaxX = item.maxX
            guard item.id != always.id, item.id != hidden.id else { continue }

            if item.minX >= hidden.maxX {
                rightMembers[item.id] = item.pid
            } else {
                guard manageable.contains(item.id) else { return nil }
                if item.maxX <= always.minX {
                    alwaysHiddenMembers[item.id] = item.pid
                } else if item.minX >= always.maxX && item.maxX <= hidden.minX {
                    hiddenMembers[item.id] = item.pid
                } else {
                    return nil
                }
            }
        }

        dividerIDs = [always.id, hidden.id]
        leftDividerID = always.id
        controlPID = always.pid
        alwaysHidden = alwaysHiddenMembers
        self.hidden = hiddenMembers
        right = rightMembers
        originalMembership = membership
        orderedItems = ordered.map(\.id).filter { $0 != always.id && $0 != hidden.id }
    }

    public func section(of item: UInt32) -> Section? {
        if right[item] != nil { return .visible }
        if hidden[item] != nil { return .hidden }
        if alwaysHidden[item] != nil { return .alwaysHidden }
        return nil
    }

    /// Finds an adjacent item within the same section, ignoring caller-owned controls.
    public func adjacent(to item: UInt32, edge: MenuBarRelocation.Edge, ignoring controls: Set<UInt32>) -> UInt32? {
        guard let section = section(of: item) else { return nil }
        let neighbors = orderedItems.filter { self.section(of: $0) == section && !controls.contains($0) }
        guard let current = neighbors.firstIndex(of: item) else { return nil }
        let index = edge == .before ? current - 1 : current + 1
        return neighbors.indices.contains(index) ? neighbors[index] : nil
    }

    /// Every captured member must remain present in the menu bar and agree with the requested exposure.
    public func verifies(
        _ exposure: MenuBarExposure, visible: [MenuBarPosition], membership: Set<UInt32>
    ) -> Bool {
        guard membership == originalMembership,
              let positions = Self.positionsByID(visible, membership: membership),
              dividerIDs.allSatisfy({ id in
                  membership.contains(id) && (positions[id]?.pid ?? controlPID) == controlPID
              }) else { return false }
        let baseline = dividerIDs.union(alwaysHidden.keys).union(hidden.keys).union(right.keys)
        guard Set(positions.keys).isSubset(of: baseline) else { return false }

        let expectations = [
            (members: alwaysHidden, shown: exposure.shows(.alwaysHidden)),
            (members: hidden, shown: exposure.shows(.hidden)),
            (members: right, shown: exposure.shows(.visible)),
        ]
        for (members, shown) in expectations {
            for (id, owner) in members {
                guard membership.contains(id),
                      shown ? positions[id]?.pid == owner : positions[id] == nil else { return false }
            }
        }
        return true
    }

    private static func positionsByID(
        _ visible: [MenuBarPosition], membership: Set<UInt32>
    ) -> [UInt32: MenuBarPosition]? {
        var positions: [UInt32: MenuBarPosition] = [:]
        for item in visible {
            guard item.id != 0, item.pid > 0, membership.contains(item.id),
                  item.minX.isFinite, item.maxX.isFinite, item.minX < item.maxX,
                  positions.updateValue(item, forKey: item.id) == nil else { return nil }
        }
        return positions
    }
}

/// Horizontal bounds for a menu bar window in the current snapshot.
public struct MenuBarPosition: Equatable, Sendable {
    public let id: UInt32
    public let pid: Int32
    public let minX: Double
    public let maxX: Double

    public init(id: UInt32, pid: Int32, minX: Double, maxX: Double) {
        self.id = id
        self.pid = pid
        self.minX = minX
        self.maxX = maxX
    }
}

/// Verifies the layout before and after shelving one external item.
public struct SingleItemShelving: Sendable {
    private let targetID: UInt32
    private let rightMembers: [UInt32: Int32]

    /// The caller checks eligibility and that all observations describe the same display and Space.
    public init?(
        target: MenuBarPosition, divider: MenuBarPosition, entrance: MenuBarPosition,
        visible: [MenuBarPosition], membership: Set<UInt32>
    ) {
        guard Set([target.id, divider.id, entrance.id]).count == 3,
              target.pid != divider.pid, divider.pid == entrance.pid,
              let positions = Self.positionsByID(visible, membership: membership),
              positions[target.id] == target, positions[divider.id] == divider,
              positions[entrance.id] == entrance,
              target.maxX <= divider.minX, divider.maxX <= entrance.minX else { return nil }

        var rightMembers: [UInt32: Int32] = [:]
        for item in visible where item.id != target.id && item.id != divider.id {
            guard item.minX >= divider.maxX else { return nil }
            rightMembers[item.id] = item.pid
        }
        targetID = target.id
        self.rightMembers = rightMembers
    }

    /// A vanished window does not count as shelved unless it still belongs to the menu bar.
    public func isShelved(visible: [MenuBarPosition], membership: Set<UInt32>) -> Bool {
        guard membership.contains(targetID),
              let positions = Self.positionsByID(visible, membership: membership),
              positions[targetID] == nil else { return false }
        return rightMembers.allSatisfy { id, pid in positions[id]?.pid == pid }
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

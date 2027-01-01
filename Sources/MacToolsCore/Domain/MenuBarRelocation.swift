/// A snapshot for verifying a move immediately beside a menu bar boundary.
public struct MenuBarRelocation: Sendable {
    public enum Edge: Equatable, Sendable { case before, after }
    public let alreadyInPlace: Bool

    private let targetID: UInt32
    private let boundaryID: UInt32
    private let membership: Set<UInt32>
    private let owners: [UInt32: Int32]
    private let fixedOrder: [UInt32]
    private let edge: Edge

    /// The caller must establish that the target is eligible and both windows share a display.
    public init?(
        target: MenuBarPosition, boundary: MenuBarPosition,
        visible: [MenuBarPosition], membership: Set<UInt32>, edge: Edge = .before, allowSameOwner: Bool = false
    ) {
        guard target.id != boundary.id, allowSameOwner || target.pid != boundary.pid,
              let ordered = Self.horizontalOrder(visible, membership: membership),
              ordered.first(where: { $0.id == target.id }) == target,
              ordered.first(where: { $0.id == boundary.id }) == boundary else { return nil }

        let ids = ordered.map(\.id)
        self.targetID = target.id
        self.boundaryID = boundary.id
        self.membership = membership
        owners = Dictionary(uniqueKeysWithValues: ordered.map { ($0.id, $0.pid) })
        fixedOrder = ids.filter { $0 != target.id }
        self.edge = edge
        alreadyInPlace = Self.isBeside(target.id, boundary.id, edge: edge, in: ids)
    }

    /// Checks the final order and window identities using a fresh authoritative snapshot.
    public func verifies(visible: [MenuBarPosition], membership: Set<UInt32>) -> Bool {
        guard membership == self.membership,
              let ordered = Self.horizontalOrder(visible, membership: membership),
              ordered.count == owners.count,
              ordered.allSatisfy({ owners[$0.id] == $0.pid }) else { return false }

        let ids = ordered.map(\.id)
        return Self.isBeside(targetID, boundaryID, edge: edge, in: ids)
            && ids.filter { $0 != targetID } == fixedOrder
    }

    private static func isBeside(_ target: UInt32, _ boundary: UInt32, edge: Edge, in ids: [UInt32]) -> Bool {
        guard let boundaryIndex = ids.firstIndex(of: boundary) else { return false }
        let index = edge == .before ? boundaryIndex - 1 : boundaryIndex + 1
        return ids.indices.contains(index) && ids[index] == target
    }

    private static func horizontalOrder(
        _ visible: [MenuBarPosition], membership: Set<UInt32>
    ) -> [MenuBarPosition]? {
        var seen = Set<UInt32>()
        guard visible.allSatisfy({ item in
            item.id != 0 && item.pid > 0 && membership.contains(item.id)
                && item.minX.isFinite && item.maxX.isFinite && item.minX < item.maxX
                && seen.insert(item.id).inserted
        }) else { return nil }

        let ordered = visible.sorted { $0.minX < $1.minX }
        guard zip(ordered, ordered.dropFirst()).allSatisfy({ left, right in
            left.maxX <= right.minX
        }) else { return nil }
        return ordered
    }
}

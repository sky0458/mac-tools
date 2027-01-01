import MacToolsCore
import Testing

struct MenuBarRelocationTests {
    private let left = MenuBarPosition(id: 1, pid: 100, minX: 0, maxX: 10)
    private let target = MenuBarPosition(id: 2, pid: 300, minX: 10, maxX: 20)
    private let middle = MenuBarPosition(id: 3, pid: 100, minX: 20, maxX: 30)
    private let boundary = MenuBarPosition(id: 4, pid: 200, minX: 30, maxX: 40)
    private let entrance = MenuBarPosition(id: 5, pid: 200, minX: 40, maxX: 50)
    private let membership: Set<UInt32> = [1, 2, 3, 4, 5, 6]

    private var initial: [MenuBarPosition] { [entrance, boundary, left, target, middle] }
    private var moved: [MenuBarPosition] {
        [entrance, movedPosition(middle, minX: 10), left, boundary, movedPosition(target, minX: 20)]
    }

    @Test func verifiesImmediatePredecessorWithUnchangedNeighbors() throws {
        let relocation = try #require(plan())

        #expect(!relocation.alreadyInPlace)
        #expect(!relocation.verifies(visible: initial, membership: membership))
        #expect(relocation.verifies(visible: moved, membership: membership))
    }

    @Test func identifiesAnExistingPlacementWithoutReordering() throws {
        let targetInPlace = movedPosition(target, minX: 20)
        let relocation = try #require(plan(target: targetInPlace, visible: moved))

        #expect(relocation.alreadyInPlace)
        #expect(relocation.verifies(visible: moved, membership: membership))
    }

    @Test func rejectsStaleSelectionAndAmbiguousGeometry() {
        let staleTarget = movedPosition(target, minX: 11)
        let ownedTarget = MenuBarPosition(id: 2, pid: 200, minX: 10, maxX: 20)
        let overlapping = MenuBarPosition(id: 3, pid: 100, minX: 19, maxX: 30)
        let invalid = MenuBarPosition(id: 3, pid: 100, minX: .nan, maxX: 30)

        #expect(plan(target: staleTarget) == nil)
        #expect(plan(target: ownedTarget, visible: [left, ownedTarget, middle, boundary, entrance]) == nil)
        #expect(plan(visible: [left, target, overlapping, boundary, entrance]) == nil)
        #expect(plan(visible: [left, target, invalid, boundary, entrance]) == nil)
        #expect(plan(visible: initial + [middle]) == nil)
        #expect(plan(membership: [1, 2, 3, 5, 6]) == nil)
    }

    @Test func rejectsChangesToOtherWindowsOrMembership() throws {
        let relocation = try #require(plan())
        let unrelatedReorder = [
            movedPosition(middle, minX: 0), movedPosition(left, minX: 10),
            movedPosition(target, minX: 20), boundary, entrance,
        ]
        let replacement = MenuBarPosition(id: 1, pid: 900, minX: 0, maxX: 10)
        let replacementSnapshot = moved.filter { $0.id != left.id } + [replacement]

        #expect(!relocation.verifies(visible: unrelatedReorder, membership: membership))
        #expect(!relocation.verifies(visible: replacementSnapshot, membership: membership))
        #expect(!relocation.verifies(visible: moved.filter { $0.id != entrance.id }, membership: membership))
        #expect(!relocation.verifies(visible: moved, membership: [1, 2, 3, 4, 5]))
        #expect(!relocation.verifies(visible: moved, membership: [1, 2, 3, 4, 5, 6, 7]))
    }

    @Test func verifiesAnAfterMoveBetweenDistinctWindowsOfTheSameConfirmedOwner() throws {
        let relocation = try #require(MenuBarRelocation(target: left, boundary: middle, visible: initial,
                                                       membership: membership, edge: .after, allowSameOwner: true))
        let moved = [movedPosition(target, minX: 0), movedPosition(middle, minX: 10),
                     movedPosition(left, minX: 20), boundary, entrance]
        #expect(!relocation.alreadyInPlace)
        #expect(relocation.verifies(visible: moved, membership: membership))
        let wrongSide = [movedPosition(target, minX: 0), movedPosition(left, minX: 10), middle, boundary, entrance]
        #expect(!relocation.verifies(visible: wrongSide, membership: membership))
    }

    @Test func aVerifiedMoveCanBeReversedToTheExactPriorOrder() throws {
        let relocation = try #require(plan())
        let reversal = try #require(relocation.reversal(visible: moved, membership: membership))
        #expect(reversal.boundary.id == middle.id)
        #expect(reversal.edge == .before)
        let current = try #require(moved.first { $0.id == target.id })
        let reverseMove = try #require(MenuBarRelocation(target: current, boundary: reversal.boundary, visible: moved,
                                                       membership: membership, edge: reversal.edge))
        #expect(reverseMove.verifies(visible: initial, membership: membership))
        #expect(relocation.verifiesRestoration(visible: initial, membership: membership))
        #expect(!relocation.verifiesRestoration(visible: moved, membership: membership))
        #expect(relocation.reversal(visible: initial, membership: membership) == nil)
        #expect(relocation.reversal(visible: moved, membership: membership.union([15])) == nil)
    }

    @Test func reversingTheOriginalRightmostItemUsesThePreviousWindowAndTrailingEdge() throws {
        let relocation = try #require(MenuBarRelocation(target: entrance, boundary: left, visible: initial,
                                                       membership: membership))
        let after = [movedPosition(entrance, minX: 0), movedPosition(left, minX: 10), movedPosition(target, minX: 20),
                     movedPosition(middle, minX: 30), movedPosition(boundary, minX: 40)]
        let reversal = try #require(relocation.reversal(visible: after, membership: membership))
        #expect(reversal.boundary.id == boundary.id)
        #expect(reversal.edge == .after)
    }

    private func plan(
        target: MenuBarPosition? = nil, visible: [MenuBarPosition]? = nil, membership: Set<UInt32>? = nil
    ) -> MenuBarRelocation? {
        MenuBarRelocation(target: target ?? self.target, boundary: boundary,
                          visible: visible ?? initial, membership: membership ?? self.membership)
    }

    private func movedPosition(_ item: MenuBarPosition, minX: Double) -> MenuBarPosition {
        MenuBarPosition(id: item.id, pid: item.pid, minX: minX, maxX: minX + (item.maxX - item.minX))
    }
}

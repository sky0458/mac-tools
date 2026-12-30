import MacToolsCore
import Testing

struct SingleItemShelvingTests {
    private let target = MenuBarPosition(id: 1, pid: 100, minX: 10, maxX: 20)
    private let divider = MenuBarPosition(id: 2, pid: 200, minX: 20, maxX: 30)
    private let other = MenuBarPosition(id: 3, pid: 300, minX: 30, maxX: 40)
    private let entrance = MenuBarPosition(id: 4, pid: 200, minX: 40, maxX: 50)
    private let membership: Set<UInt32> = [1, 2, 3, 4]

    @Test func verifiesInvisibleTargetStillBelongsToMenuBar() throws {
        let shelving = try #require(plan())

        #expect(shelving.isShelved(visible: [other, entrance], membership: membership))
        #expect(!shelving.isShelved(visible: [other, entrance], membership: [2, 3, 4]))
        #expect(!shelving.isShelved(visible: [target, other, entrance], membership: membership))
    }

    @Test func rejectsAnAdditionalLeftOrOverlappingItem() {
        let alsoLeft = MenuBarPosition(id: 5, pid: 500, minX: 0, maxX: 10)
        let overlapping = MenuBarPosition(id: 5, pid: 500, minX: 29, maxX: 35)
        let displacedTarget = MenuBarPosition(id: 1, pid: 100, minX: 19, maxX: 21)

        #expect(plan(visible: [target, divider, other, entrance, alsoLeft], membership: [1, 2, 3, 4, 5]) == nil)
        #expect(plan(visible: [target, divider, other, entrance, overlapping], membership: [1, 2, 3, 4, 5]) == nil)
        #expect(SingleItemShelving(target: displacedTarget, divider: divider, entrance: entrance,
                                   visible: [displacedTarget, divider, other, entrance], membership: membership) == nil)
    }

    @Test func requiresEachControlAndTheTargetToMatchTheLiveSnapshot() {
        let staleTarget = MenuBarPosition(id: 1, pid: 900, minX: 10, maxX: 20)
        let ownTarget = MenuBarPosition(id: 1, pid: 200, minX: 10, maxX: 20)
        let foreignEntrance = MenuBarPosition(id: 4, pid: 900, minX: 40, maxX: 50)

        #expect(plan(visible: [staleTarget, divider, other, entrance]) == nil)
        #expect(plan(visible: [target, divider, other]) == nil)
        #expect(plan(visible: [target, divider, other, entrance, entrance]) == nil)
        #expect(plan(membership: [1, 2, 4]) == nil)
        #expect(SingleItemShelving(target: ownTarget, divider: divider, entrance: entrance,
                                   visible: [ownTarget, divider, other, entrance], membership: membership) == nil)
        #expect(SingleItemShelving(target: target, divider: divider, entrance: foreignEntrance,
                                   visible: [target, divider, other, foreignEntrance], membership: membership) == nil)
    }

    @Test func verificationChecksEveryOriginalRightItemByWindowAndOwner() throws {
        let shelving = try #require(plan())
        let resized = MenuBarPosition(id: 3, pid: 300, minX: 45, maxX: 49)
        let reused = MenuBarPosition(id: 3, pid: 900, minX: 30, maxX: 40)

        #expect(shelving.isShelved(visible: [resized, entrance], membership: membership))
        #expect(!shelving.isShelved(visible: [other], membership: membership))
        #expect(!shelving.isShelved(visible: [entrance], membership: membership))
        #expect(!shelving.isShelved(visible: [reused, entrance], membership: membership))
        #expect(!shelving.isShelved(visible: [other, entrance, entrance], membership: membership))
        #expect(!shelving.isShelved(visible: [other, entrance], membership: [1, 2, 4]))
    }

    private func plan(
        visible: [MenuBarPosition]? = nil, membership: Set<UInt32>? = nil
    ) -> SingleItemShelving? {
        SingleItemShelving(target: target, divider: divider, entrance: entrance,
                           visible: visible ?? [target, divider, other, entrance],
                           membership: membership ?? self.membership)
    }
}

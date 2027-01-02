import MacToolsCore
import Testing

struct MenuBarSectionsTests {
    private let left = MenuBarPosition(id: 1, pid: 100, minX: 0, maxX: 10)
    private let always = MenuBarPosition(id: 2, pid: 200, minX: 10, maxX: 20)
    private let middle = MenuBarPosition(id: 3, pid: 300, minX: 20, maxX: 30)
    private let hidden = MenuBarPosition(id: 4, pid: 200, minX: 30, maxX: 40)
    private let right = MenuBarPosition(id: 5, pid: 500, minX: 40, maxX: 50)
    private let entrance = MenuBarPosition(id: 6, pid: 200, minX: 60, maxX: 70)
    private let membership: Set<UInt32> = [1, 2, 3, 4, 5, 6]

    @Test func separatesRegularExpansionFromExplicitAll() throws {
        let layout = try #require(makeLayout())
        let collapsed = [right, entrance]
        let regular = [middle, right, entrance]
        let all = [left, middle, right, entrance]

        #expect(layout.alwaysHiddenCount == 1)
        #expect(layout.hiddenCount == 1)
        #expect(layout.visibleCount == 2)
        #expect(layout.verifies(.collapsed, visible: collapsed, membership: membership))
        #expect(layout.verifies(.regular, visible: regular, membership: membership))
        #expect(layout.verifies(.all, visible: all, membership: membership))
        #expect(!layout.verifies(.collapsed, visible: regular, membership: membership))
        #expect(!layout.verifies(.regular, visible: all, membership: membership))
        #expect(!layout.verifies(.all, visible: regular, membership: membership))
    }

    @Test func rejectsUnmanageableWindowsInEitherHiddenSection() {
        let extra = MenuBarPosition(id: 7, pid: 700, minX: -10, maxX: 0)
        #expect(makeLayout(manageable: [1]) == nil)
        #expect(makeLayout(manageable: [3]) == nil)
        #expect(makeLayout(visible: [left, always, middle, hidden, right, entrance, extra],
                           membership: [1, 2, 3, 4, 5, 6, 7]) == nil)
        #expect(makeLayout() != nil)
    }

    @Test func rejectsMissingDuplicateAndClippedBaselineWindows() {
        let clippedMiddle = MenuBarPosition(id: 3, pid: 300, minX: 19, maxX: 25)
        let emptyMiddle = MenuBarPosition(id: 3, pid: 300, minX: 20, maxX: 20)
        let overlappingRight = MenuBarPosition(id: 7, pid: 700, minX: 46, maxX: 51)

        #expect(makeLayout(visible: [left, always, middle, right, entrance]) == nil)
        #expect(makeLayout(visible: [left, always, middle, hidden, right, entrance, right]) == nil)
        #expect(makeLayout(visible: [left, always, clippedMiddle, hidden, right, entrance]) == nil)
        #expect(makeLayout(visible: [left, always, emptyMiddle, hidden, right, entrance]) == nil)
        #expect(makeLayout(visible: [left, always, middle, hidden, right, entrance, overlappingRight],
                           membership: [1, 2, 3, 4, 5, 6, 7]) == nil)
    }

    @Test func keepsTheEntranceAndRequiresOriginalMembershipAndOwners() throws {
        let layout = try #require(makeLayout())
        let reusedEntrance = MenuBarPosition(id: 6, pid: 999, minX: 60, maxX: 70)
        let reusedRight = MenuBarPosition(id: 5, pid: 999, minX: 40, maxX: 50)
        let movedEntrance = MenuBarPosition(id: 6, pid: 200, minX: 65, maxX: 75)

        #expect(!layout.verifies(.collapsed, visible: [right, entrance], membership: [2, 3, 4, 5, 6]))
        #expect(!layout.verifies(.collapsed, visible: [right, entrance], membership: [1, 3, 4, 5, 6]))
        #expect(!layout.verifies(.collapsed, visible: [right, reusedEntrance], membership: membership))
        #expect(!layout.verifies(.collapsed, visible: [reusedRight, entrance], membership: membership))
        #expect(!layout.verifies(.collapsed, visible: [right], membership: membership))
        #expect(layout.verifies(.collapsed, visible: [right, movedEntrance], membership: membership))
    }

    @Test func findsPhysicalNeighborsWithoutCrossingDividersOrSelectingTheHostControl() throws {
        let afterEntrance = MenuBarPosition(id: 7, pid: 600, minX: 70, maxX: 80)
        let layout = try #require(makeLayout(visible: [middle, hidden, afterEntrance, left, right, always, entrance],
                                             membership: membership.union([7])))

        #expect(layout.orderedItems == [1, 3, 5, 6, 7])
        #expect(layout.section(of: left.id) == .alwaysHidden)
        #expect(layout.section(of: middle.id) == .hidden)
        #expect(layout.section(of: right.id) == .visible)
        #expect(layout.section(of: hidden.id) == nil)
        #expect(layout.adjacent(to: right.id, edge: .after, ignoring: [entrance.id]) == afterEntrance.id)
        #expect(layout.adjacent(to: right.id, edge: .before, ignoring: [entrance.id]) == nil)
        #expect(layout.adjacent(to: middle.id, edge: .after, ignoring: [entrance.id]) == nil)
    }

    @Test func rebuildsTheLegacySectionAfterADirectDividerDrag() throws {
        let before = try #require(makeLayout())
        let movedHidden = MenuBarPosition(id: hidden.id, pid: hidden.pid, minX: 21, maxX: 24)
        let movedMiddle = MenuBarPosition(id: middle.id, pid: middle.pid, minX: 25, maxX: 32)
        let after = try #require(MenuBarSectionLayout(firstDivider: always, secondDivider: movedHidden, entrance: entrance,
            visible: [left, always, movedHidden, movedMiddle, right, entrance], membership: membership, manageable: [1, 3]))

        #expect(before.section(of: middle.id) == .hidden)
        #expect(after.section(of: middle.id) == .visible)
        #expect(after.verifies(.collapsed, visible: [movedMiddle, right, entrance], membership: membership))
        #expect(!before.verifies(.collapsed, visible: [movedMiddle, right, entrance], membership: membership))
    }

    @Test func dividerCreationOrderDoesNotDetermineWhichSectionItBorders() throws {
        let reversed = try #require(MenuBarSectionLayout(firstDivider: hidden, secondDivider: always, entrance: entrance,
            visible: [left, always, middle, hidden, right, entrance], membership: membership, manageable: [1, 3]))
        #expect(reversed == makeLayout())
        #expect(reversed.leftDividerID == always.id)

        let entranceBetweenDividers = MenuBarPosition(id: entrance.id, pid: entrance.pid, minX: 20, maxX: 30)
        #expect(MenuBarSectionLayout(firstDivider: always, secondDivider: hidden, entrance: entranceBetweenDividers,
            visible: [left, always, entranceBetweenDividers, hidden, right], membership: membership,
            manageable: [1]) == nil)
    }

    @Test func clickingAnExpandedBarAlwaysCollapsesIt() {
        #expect(MenuBarExposure.collapsed.ordinaryToggleTarget == .regular)
        #expect(MenuBarExposure.regular.ordinaryToggleTarget == .collapsed)
        #expect(MenuBarExposure.all.ordinaryToggleTarget == .collapsed)
    }

    private func makeLayout(
        visible: [MenuBarPosition]? = nil, membership: Set<UInt32>? = nil,
        manageable: Set<UInt32> = [1, 3]
    ) -> MenuBarSectionLayout? {
        MenuBarSectionLayout(firstDivider: always, secondDivider: hidden, entrance: entrance,
                             visible: visible ?? [entrance, right, always, left, middle, hidden],
                             membership: membership ?? self.membership, manageable: manageable)
    }
}

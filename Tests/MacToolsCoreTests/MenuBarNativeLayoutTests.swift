import Foundation
import MacToolsCore
import Testing

struct MenuBarNativeLayoutTests {
    private let host = "org.example.mactools"
    private let ordinary = "org.example.ordinary"
    private let alwaysHidden = "org.example.always"
    private let visible = "org.example.visible"

    @Test func hidesTheTwoSectionsIndependentlyAndRequiresLiveReadback() throws {
        let layout = try #require(makeLayout([item(alwaysHidden, at: 10), item(ordinary, at: 35), item(visible, at: 75)]))
        let newApp = "org.example.new"
        let running = Set([host, ordinary, alwaysHidden, visible, newApp])

        #expect(layout.allowedBundles(for: .collapsed, running: running, ownBundle: host) == [host, visible, newApp])
        #expect(layout.allowedBundles(for: .regular, running: running, ownBundle: host) == [host, ordinary, visible, newApp])
        #expect(layout.allowedBundles(for: .all, running: running, ownBundle: host) == running)
        #expect(layout.verifies(.collapsed, drawn: [host, visible], ownBundle: host))
        #expect(layout.verifies(.regular, drawn: [host, ordinary, visible], ownBundle: host))
        #expect(!layout.verifies(.collapsed, drawn: [visible], ownBundle: host))
        #expect(!layout.verifies(.collapsed, drawn: [host, ordinary, visible], ownBundle: host))
    }

    @Test func missingUnrelatedIconsDoNotInvalidateTheRequestedCollapse() throws {
        let siri = "com.apple.Siri"
        let helper = "org.example.helper"
        let layout = try #require(makeLayout([
            item(alwaysHidden, at: 10), item(ordinary, at: 35), item(siri, at: 65), item(helper, at: 75),
        ]))
        let allowed = layout.allowedBundles(for: .collapsed, running: [siri, helper], ownBundle: host)

        #expect(allowed == [host, siri, helper])
        #expect(layout.verifies(.collapsed, drawn: [host], ownBundle: host))
        #expect(!layout.verifies(.collapsed, drawn: [host, ordinary], ownBundle: host))
        #expect(!layout.verifies(.collapsed, drawn: [siri, helper], ownBundle: host))
    }

    @Test func aLaunchOnlyCallsForRecoveryWhenTheSameHiddenItemIsStillDrawn() throws {
        let layout = try #require(makeLayout([item(alwaysHidden, at: 10), item(ordinary, at: 35), item(visible, at: 75)]))
        let arrival = "org.example.arrival"

        #expect(layout.readback(.collapsed, observations: [[host, visible, arrival]], ownBundle: host) == .verified)
        #expect(layout.readback(.collapsed, observations: [[host, ordinary], [host, visible]], ownBundle: host) == .verified)
        #expect(layout.readback(.collapsed, observations: [[host, ordinary], [ordinary]], ownBundle: host) == .incomplete)
        #expect(layout.readback(.collapsed, observations: [[host, ordinary], [host, alwaysHidden]], ownBundle: host) == .incomplete)
        #expect(layout.readback(.collapsed, observations: [[host, ordinary], [host, ordinary, arrival]],
                                ownBundle: host) == .hiddenItemsVisible)
        #expect(layout.readback(.regular, observations: [[host, ordinary, arrival]], ownBundle: host) == .verified)
    }

    @Test func usesNewPositionsAfterAnItemOrDividerMoves() throws {
        let before = try #require(makeLayout([item(ordinary, at: 35), item(visible, at: 75)]))
        let movedItem = try #require(makeLayout([item(ordinary, at: 10), item(visible, at: 75)]))
        let movedDivider = try #require(makeLayout([item(ordinary, at: 10), item(visible, at: 75)], always: 5))

        #expect(before.section(for: ordinary) == .hidden)
        #expect(movedItem.section(for: ordinary) == .alwaysHidden)
        #expect(movedDivider.section(for: ordinary) == .hidden)
        #expect(movedDivider.verifies(.regular, drawn: [host, ordinary, visible], ownBundle: host))
        #expect(makeLayout([item(ordinary, at: 35)], always: 48) == nil)
    }

    @Test func reinstallDoesNotPromoteIconsLeftOfARestoredMarker() throws {
        let unrelated = "org.example.new"
        let later = try #require(makeLayout([item(ordinary, at: 10), item(visible, at: 12), item(unrelated, at: 16)]))
        let saved: [String: MenuBarSectionLayout.Section] = [ordinary: .hidden, alwaysHidden: .alwaysHidden, visible: .visible]
        let restored = later.retaining(saved)

        #expect(restored.sections == saved.merging([unrelated: .hidden]) { old, _ in old })
        #expect(restored.allowedBundles(for: .regular, running: [alwaysHidden, ordinary, unrelated], ownBundle: host)
            == [host, ordinary, visible, unrelated])
        #expect(later.retaining([:]).hiddenBundles(for: .regular).isEmpty)
    }

    @Test func aConfirmedDragOnlyChangesTheAffectedAssignments() throws {
        let before = try #require(makeLayout([item(ordinary, at: 35), item(visible, at: 75)]))
        let after = try #require(makeLayout([item(ordinary, at: 10), item(visible, at: 32)]))
        let saved = before.retaining([:]).sections

        #expect(after.retaining(saved, previous: before).sections == saved)
        #expect(after.retaining(saved, previous: before, drag: .items([ordinary])).sections
            == [ordinary: .alwaysHidden, visible: .visible])
        #expect(after.retaining(saved, previous: before, drag: .boundary).sections
            == [ordinary: .alwaysHidden, visible: .hidden])
    }

    @Test func keepsTheToolboxVisibleBetweenDividersEvenWhenTheyWereCreatedInReverse() throws {
        let layout = try #require(MenuBarNativeLayout(display: 1, firstDivider: frame(50), secondDivider: frame(20),
            items: [item(host, at: 28), item(ordinary, at: 38), item(alwaysHidden, at: 10), item(visible, at: 75)],
            ownBundle: host))

        #expect(!layout.firstDividerIsLeft)
        #expect(layout.section(for: ordinary) == .hidden)
        #expect(layout.section(for: alwaysHidden) == .alwaysHidden)
        #expect(layout.allowedBundles(for: .collapsed, running: [host, ordinary, alwaysHidden, visible], ownBundle: host)
            == [host, visible])
        #expect(layout.verifies(.collapsed, drawn: [host, visible], ownBundle: host))
    }

    @Test func preservesVisibleSiblingsAndDoesNotMistakeDisplayCopiesForASeparatePlacement() throws {
        let layout = try #require(makeLayout([
            item(ordinary, at: 35), item(ordinary, at: 75, display: 2),
            item(alwaysHidden, at: 10), item(alwaysHidden, at: 75),
            item(visible, at: 10, display: 2), item("com.apple.MenuBarAgent", at: 10, system: true),
        ]))

        #expect(layout.section(for: ordinary) == .hidden)
        #expect(layout.section(for: alwaysHidden) == .visible)
        #expect(layout.section(for: visible) == .visible)
        #expect(layout.section(for: "com.apple.MenuBarAgent") == nil)
        #expect(layout.hiddenBundles(for: .collapsed) == [ordinary])
        #expect(makeLayout([item(nil, at: 75)]) == nil)
    }

    private func item(_ bundle: String?, at x: CGFloat, display: UInt32 = 1, system: Bool = false) -> MenuBarNativeLayout.Item {
        .init(bundle: bundle, frame: frame(x), display: display, systemControl: system)
    }

    private func frame(_ x: CGFloat) -> CGRect { CGRect(x: x, y: 0, width: 6, height: 22) }

    private func makeLayout(_ items: [MenuBarNativeLayout.Item], always: CGFloat = 20) -> MenuBarNativeLayout? {
        MenuBarNativeLayout(display: 1, firstDivider: frame(always), secondDivider: frame(50),
                            items: items, ownBundle: host)
    }
}

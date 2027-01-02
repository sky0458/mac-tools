import Foundation
import MacToolsCore
import Testing

@Test func activatingAResultRequiresTheSameRunningOwnerAndDisplay() {
    let launched = Date(timeIntervalSince1970: 1_750_000_000)
    let selected = MenuBarTextItem(id: 9, pid: 40, appName: "Example", title: "Status", bundleID: "org.example.fixture",
                                   displayID: 3, minX: 50, ownerStartedAt: launched)
    let moved = MenuBarTextItem(id: 9, pid: 40, appName: "Example", title: "Updated", bundleID: "org.example.fixture",
                                displayID: 3, minX: 90, ownerStartedAt: launched)
    let restarted = MenuBarTextItem(id: 9, pid: 40, appName: "Example", title: "Status", bundleID: "org.example.fixture",
                                    displayID: 3, minX: 50, ownerStartedAt: launched.addingTimeInterval(1))
    let differentDisplay = MenuBarTextItem(id: 9, pid: 40, appName: "Example", title: "Status", bundleID: "org.example.fixture",
                                           displayID: 5, minX: 50, ownerStartedAt: launched)
    let uncertain = MenuBarTextItem(id: 9, pid: 40, appName: "Example", title: "Status", bundleID: "org.example.fixture",
                                    displayID: 3, minX: 50)

    #expect(selected.matchesVisibleActivation(moved))
    #expect(!selected.matchesVisibleActivation(restarted))
    #expect(!selected.matchesVisibleActivation(differentDisplay))
    #expect(!uncertain.matchesVisibleActivation(selected))
}

@Test func accessibilityRowsRevalidateTheOwnerAndFrameRatherThanTheListNumber() {
    let frame = CGRect(x: 50, y: 0, width: 20, height: 22)
    let launch = Date(timeIntervalSince1970: 1_750_000_000)
    let original = MenuBarTextItem(id: 1, pid: 10, appName: "Example", title: nil, bundleID: "org.example.fixture",
                                  displayID: 3, minX: 50, ownerStartedAt: launch, accessibilityFrame: frame)
    let refreshed = MenuBarTextItem(id: 7, pid: 10, appName: "Example", title: nil, bundleID: "org.example.fixture",
                                   displayID: 3, minX: 50, ownerStartedAt: launch, accessibilityFrame: frame)
    let sibling = MenuBarTextItem(id: 1, pid: 10, appName: "Example", title: nil, bundleID: "org.example.fixture",
                                 displayID: 3, minX: 90, ownerStartedAt: launch, accessibilityFrame: frame.offsetBy(dx: 40, dy: 0))

    #expect(original.matchesVisibleActivation(refreshed))
    #expect(!original.matchesVisibleActivation(sibling))
}

struct MenuBarTextListTests {
    @Test func redactedAndBlankTitlesUseAnApplicationName() {
        let redacted = item(1, app: "控制中心", bundle: "com.apple.controlcenter")
        let blank = item(2, app: "  示例应用 ", title: " \n ")
        let anonymous = item(3, app: " ")

        #expect(redacted.name == "控制中心")
        #expect(!redacted.isKnownLocked)
        #expect(blank.name == "示例应用")
        #expect(blank.applicationName == "示例应用")
        #expect(anonymous.name == "未知状态项")
        #expect(anonymous.applicationName == "未知应用")
    }

    @Test func lockedItemsRequireAnExactOwnerAndRawTitle() {
        let clock = item(1, title: "Clock", bundle: "com.apple.controlcenter")
        let controlCenter = item(2, title: "BentoBox", bundle: "com.apple.controlcenter")
        let siri = item(3, title: "Siri", bundle: "com.apple.systemuiserver")

        #expect(clock.isKnownLocked && clock.name == "时钟")
        #expect(controlCenter.isKnownLocked && controlCenter.name == "控制中心")
        #expect(siri.isKnownLocked && siri.name == "Siri")
        #expect(!item(4, title: "Clock", bundle: "com.example.Clock").isKnownLocked)
        #expect(!item(5, title: "Clock").isKnownLocked)
        #expect(!item(6, title: " Clock ", bundle: "com.apple.controlcenter").isKnownLocked)
        #expect(!item(7, title: "AudioVideoModule", bundle: "com.apple.controlcenter").isKnownLocked)
    }

    @Test func recognizesTheSystemInputMenuIndependentlyOfItsCurrentLanguage() {
        let system = item(1, title: "简体拼音", bundle: "com.apple.TextInputMenuAgent")
        let agent = MenuBarTextItem(id: 2, pid: 30, appName: "MenuBarAgent", title: "ABC", bundleID: "com.apple.MenuBarAgent",
                                    displayID: 1, minX: 120, isInputSourceMenu: true)
        let app = item(3, title: "简体拼音", bundle: "org.example.inputmethod")

        #expect(system.isInputSourceMenu && system.isKnownLocked && system.name == "输入法菜单")
        #expect(agent.isInputSourceMenu && agent.isKnownLocked && agent.name == "输入法菜单")
        #expect(!app.isInputSourceMenu && !app.isKnownLocked)
    }

    @Test func searchMatchesDisplayedNameAndApplicationWithoutCaseOrAccents() {
        let weather = item(1, app: "Café Companion", title: "Météo")
        let clock = item(2, app: "控制中心", title: "Clock", bundle: "com.apple.controlcenter")
        let candidates = [weather, clock]

        #expect(MenuBarTextList.visibleItems(candidates, matching: "  METEO \n") == [weather])
        #expect(MenuBarTextList.visibleItems(candidates, matching: "cafe") == [weather])
        #expect(MenuBarTextList.visibleItems(candidates, matching: "时钟") == [clock])
        #expect(MenuBarTextList.visibleItems(candidates, matching: "clock") == [clock])
        #expect(MenuBarTextList.visibleItems(candidates, matching: "BentoBox").isEmpty)
    }

    @Test func keepsOneObservationAndOrdersByDisplayAndPosition() {
        let external = item(1, display: 2, minX: 0)
        let right = item(2, title: "Right", minX: 20)
        let duplicate = item(2, title: "Stale", minX: 0)
        let left = item(3, minX: 10)
        let tied = item(4, minX: 10)
        let candidates = [external, right, duplicate, tied, left]

        #expect(MenuBarTextList.visibleItems(candidates, matching: " ").map(\.id) == [3, 4, 2, 1])
        #expect(MenuBarTextList.visibleItems(candidates, matching: "right") == [right])
        #expect(MenuBarTextList.visibleItems(candidates, matching: "stale").isEmpty)
    }

    private func item(
        _ id: UInt32, app: String? = nil, title: String? = nil, bundle: String? = nil,
        display: UInt32 = 1, minX: Double = 0
    ) -> MenuBarTextItem {
        MenuBarTextItem(id: id, pid: Int32(id), appName: app, title: title,
                        bundleID: bundle, displayID: display, minX: minX)
    }
}

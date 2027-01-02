import Foundation
import MacToolsCore
import Testing

struct MenuBarDisplayTests {
    @Test func identifiesExternalAndNotchedMenuBarsInGlobalCoordinates() throws {
        let primary = try #require(MenuBarDisplay(id: 1, bounds: CGRect(x: 0, y: 0, width: 1728, height: 1117), menuBarHeight: 42))
        let external = try #require(MenuBarDisplay(id: 2, bounds: CGRect(x: -1440, y: -120, width: 1440, height: 900), menuBarHeight: 24))
        let displays = [primary, external]

        #expect(MenuBarDisplay.containing(CGRect(x: -90, y: -118, width: 22, height: 18), among: displays)?.id == 2)
        #expect(MenuBarDisplay.containing(CGRect(x: 1670, y: 29, width: 22, height: 20), among: displays)?.id == 1)
        #expect(MenuBarDisplay.containing(CGRect(x: -90, y: -82, width: 22, height: 18), among: displays) == nil)
    }

    @Test func overlappingMirrorBandsAndInvalidGeometryCannotVerifyAPlacement() throws {
        let bounds = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let first = try #require(MenuBarDisplay(id: 1, bounds: bounds, menuBarHeight: 24))
        let mirror = try #require(MenuBarDisplay(id: 2, bounds: bounds, menuBarHeight: 24))
        let window = CGRect(x: 1300, y: 1, width: 20, height: 22)

        #expect(MenuBarDisplay.containing(window, among: [first, mirror]) == nil)
        #expect(MenuBarDisplay.containing(.null, among: [first]) == nil)
        #expect(MenuBarDisplay(id: 2, bounds: bounds, menuBarHeight: .infinity) == nil)
    }

    @Test func detectsMenusAttachedToTheManagedDisplay() throws {
        let display = try #require(MenuBarDisplay(id: 2, bounds: CGRect(x: -1440, y: -120, width: 1440, height: 900), menuBarHeight: 26))

        #expect(display.hasAttachedMenu(CGRect(x: -320, y: -92, width: 260, height: 420)))
        #expect(!display.hasAttachedMenu(CGRect(x: -320, y: -118, width: 26, height: 22)))
        #expect(!display.hasAttachedMenu(CGRect(x: -320, y: -72, width: 260, height: 420)))
        #expect(!display.hasAttachedMenu(CGRect(x: 400, y: -92, width: 260, height: 420)))
    }
}

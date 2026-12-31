import Foundation
import MacToolsCore
import Testing

struct LauncherEntryTests {
    @Test func placesThePanelOnASecondaryDisplayAndClampsItToSmallBounds() {
        let size = CGSize(width: 490, height: 274)
        let secondary = CGRect(x: -1500, y: 24, width: 1440, height: 900)

        #expect(LauncherPanelOptions.Position.center.origin(for: size, in: secondary) == CGPoint(x: -1025, y: 375))
        #expect(LauncherPanelOptions.Position.upper.origin(for: size, in: secondary) == CGPoint(x: -1025, y: 590))
        let small = CGRect(x: -120, y: 21, width: 400, height: 250)
        #expect(LauncherPanelOptions.Position.upper.origin(for: size, in: small) == small.origin)
    }

    @Test func findsApplicationsByDisplayedNameOrAllAliasTerms() {
        let first = LauncherItem(id: "one", name: "系统设置", aliases: ["System Settings"],
                                 target: .application(bundleIdentifier: "example.first"))
        let second = LauncherItem(id: "two", name: "访达", aliases: ["File Finder"],
                                  target: .application(bundleIdentifier: "example.second"))
        let catalog = LauncherCatalog(items: [first, second])

        #expect(catalog.search(" ") == [first, second])
        #expect(catalog.search("系统") == [first])
        #expect(catalog.search("system SETTINGS") == [first])
        #expect(catalog.search("file settings").isEmpty)
    }

    @Test func disablesOrChangesTheLauncherBindingWithoutChangingSettingsOrMenuBar() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let repository = SettingsRepository(file: directory.appendingPathComponent("settings.json"))
        let settings = Shortcut(keyCode: 43, keyLabel: ",", modifiers: .control)
        try repository.save(SavedSettings(menuBarEnabled: true, settingsShortcut: settings))
        let preferences = ShortcutPreferences(repository: repository)

        #expect(try preferences.chosen(for: .launcher) == Shortcut(keyCode: 49, keyLabel: "空格", modifiers: .option))

        try preferences.set(nil, for: .launcher)
        #expect(try preferences.chosen(for: .launcher) == nil)
        #expect(try preferences.chosen(for: .settings) == settings)

        let changed = Shortcut(keyCode: 49, keyLabel: "空格", modifiers: [.control, .option])
        try preferences.set(changed, for: .launcher)
        #expect(try preferences.chosen(for: .launcher) == changed)
        #expect(try repository.read().menuBarEnabled)
    }
}

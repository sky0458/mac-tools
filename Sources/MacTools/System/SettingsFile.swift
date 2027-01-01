#if os(macOS)
import Foundation
import MacToolsCore

enum SettingsFile {
    static func repository() -> SettingsRepository? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first.map { SettingsRepository(file: $0.appendingPathComponent("MacTools/settings.json")) }
    }

    static func launcherRepository() -> LauncherLibraryRepository? {
        launcherDirectory().map { LauncherLibraryRepository(file: $0.appendingPathComponent("library.json")) }
    }

    static func launcherIconsDirectory() -> URL? {
        launcherDirectory()?.appendingPathComponent("Icons", isDirectory: true)
    }

    private static func launcherDirectory() -> URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first?.appendingPathComponent("MacTools/Launcher", isDirectory: true)
    }

    static func notesDirectory() -> URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first?.appendingPathComponent("MacTools/Notes", isDirectory: true)
    }

    static func migrationDirectory() -> URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first?.appendingPathComponent("MacTools/Migrations", isDirectory: true)
    }
}
#endif

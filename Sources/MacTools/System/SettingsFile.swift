#if os(macOS)
import Foundation
import MacToolsCore

enum SettingsFile {
    static func repository() -> SettingsRepository? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first.map { SettingsRepository(file: $0.appendingPathComponent("MacTools/settings.json")) }
    }

    static func launcherRepository() -> LauncherLibraryRepository? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first.map { LauncherLibraryRepository(file: $0.appendingPathComponent("MacTools/Launcher/library.json")) }
    }

    static func notesRepository() -> NotesWorkspaceRepository? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first.map {
            let base = $0.appendingPathComponent("MacTools/Notes", isDirectory: true)
            return NotesWorkspaceRepository(root: base.appendingPathComponent("Workspace", isDirectory: true),
                                            recoveryRoot: base.appendingPathComponent("Recovery", isDirectory: true))
        }
    }
}
#endif

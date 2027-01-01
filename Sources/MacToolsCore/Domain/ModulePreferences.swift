/// The user's module choices, including the defaults for settings saved before independent switches existed.
public struct ModulePreferences {
    private let repository: SettingsRepository?

    public init(repository: SettingsRepository?) { self.repository = repository }

    public func launcherEnabled() throws -> Bool {
        try repository?.read().launcherEnabled ?? true
    }

    public func setLauncherEnabled(_ enabled: Bool) throws {
        guard let repository else { throw Failure.unavailable }
        try repository.update { $0.launcherEnabled = enabled }
    }

    public func notesEnabled(previouslyUsed: @autoclosure () -> Bool) throws -> Bool {
        try repository?.read().notesEnabled ?? previouslyUsed()
    }

    public func setNotesEnabled(_ enabled: Bool) throws {
        guard let repository else { throw Failure.unavailable }
        try repository.update { $0.notesEnabled = enabled }
    }

    public enum Failure: Error { case unavailable }
}

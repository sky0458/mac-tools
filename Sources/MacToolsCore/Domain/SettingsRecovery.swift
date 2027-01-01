import Foundation

/// Recovers unreadable settings while preserving the failed document and guarding newer schemas.
public struct SettingsRecovery {
    public enum Status: Equatable, Sendable { case readable, backupAvailable, unavailable, newerSchema }
    public enum Failure: Error { case alreadyReadable, unavailable }

    private let repository: SettingsRepository?

    public init(repository: SettingsRepository?) { self.repository = repository }

    public func status() -> Status {
        guard let repository else { return .unavailable }
        do {
            _ = try repository.read()
            return .readable
        } catch SettingsRepository.Failure.unsupportedSchema {
            return .newerSchema
        } catch is DecodingError {
            return (try? repository.verifiedPreviousBytes()) != nil ? .backupAvailable : .unavailable
        } catch {
            return .unavailable
        }
    }

    public func restore() throws {
        guard let repository else { throw Failure.unavailable }
        let lease = try repository.lease()
        defer { withExtendedLifetime(lease) {} }
        guard let original = try repository.originalBytes() else { throw Failure.alreadyReadable }
        do {
            _ = try repository.decode(original)
            throw Failure.alreadyReadable
        } catch is DecodingError {
            let previous = try repository.verifiedPreviousBytes()
            try repository.archiveAndRestore(original, using: previous)
        }
    }
}

import Foundation

/// A group of application settings owned by one migration source.
public protocol MigratableSettings: Codable, Equatable, Sendable {
    /// Stable prefix used for the source's recovery records.
    static var migrationName: String { get }
    init(_ settings: SavedSettings)
    func installing(in settings: inout SavedSettings)
}

struct SettingsMigrationRecord<Scope: MigratableSettings>: Codable, Equatable, Sendable {
    enum Phase: String, Codable, Sendable { case prepared, committed, undoing, undone }

    let version: Int
    let id: String
    let createdAt: Date
    let original: Scope
    let imported: Scope
    var phase: Phase

    init(id: String, before: Scope, after: Scope, at date: Date) {
        version = 1
        self.id = id
        createdAt = date
        original = before
        imported = after
        phase = .prepared
    }
}

/// Applies or reverses one preference scope using a verified write-ahead record.
public actor SettingsMigrationStore<Scope: MigratableSettings> {
    public enum Failure: Error, Equatable {
        case unavailable, invalidBatch, stateChanged, transactionPending, noChanges, undoUnavailable
    }

    public struct Proposal: Sendable {
        public let batchID: String
        public let before: Scope
        public let after: Scope
        public let alreadyApplied: Bool

        public var hasChanges: Bool { before != after }
    }

    public struct Receipt: Sendable {
        public enum Outcome: Sendable, Equatable { case applied, alreadyApplied, undone }
        public let outcome: Outcome
        public let needsJournalVerification: Bool
    }

    public struct HistoryItem: Sendable {
        public let batchID: String
        public let date: Date
    }

    private let settings: SettingsRepository?
    private let journal: SettingsMigrationRepository<Scope>?

    public init(settings: SettingsRepository?, journalDirectory: URL?) {
        self.settings = settings
        journal = journalDirectory.map { SettingsMigrationRepository<Scope>(directory: $0) }
    }

    public func propose(id: String, updating change: @Sendable (inout Scope) -> Void) throws -> Proposal {
        guard let settings, let journal else { throw Failure.unavailable }
        let lease = try settings.lease()
        defer { withExtendedLifetime(lease) {} }
        let current = Scope(try settings.read())
        if let found = try journal.read(id) {
            let record = resolved(found, against: current, in: journal)
            if record.phase == .committed {
                return Proposal(batchID: id, before: current, after: current, alreadyApplied: true)
            }
            guard record.phase != .undoing else { throw Failure.transactionPending }
            guard current == record.original else { throw Failure.stateChanged }
            return Proposal(batchID: id, before: record.original, after: record.imported, alreadyApplied: false)
        }
        var candidate = current
        change(&candidate)
        return Proposal(batchID: id, before: current, after: candidate, alreadyApplied: false)
    }

    public func apply(_ proposal: Proposal, at date: Date = .now) throws -> Receipt {
        guard let settings, let journal else { throw Failure.unavailable }
        let lease = try settings.lease()
        defer { withExtendedLifetime(lease) {} }
        let original = try settings.read()
        let current = Scope(original)
        var record = try journal.read(proposal.batchID).map { resolved($0, against: current, in: journal) }
            ?? SettingsMigrationRecord<Scope>(id: proposal.batchID, before: proposal.before, after: proposal.after, at: date)
        if record.phase == .committed { return Receipt(outcome: .alreadyApplied, needsJournalVerification: false) }
        guard record.phase != .undoing else { throw Failure.transactionPending }
        guard current == proposal.before, record.original == proposal.before, record.imported == proposal.after else {
            throw Failure.stateChanged
        }
        guard proposal.hasChanges else { throw Failure.noChanges }
        record.phase = .prepared
        try journal.save(record)
        var next = original
        proposal.after.installing(in: &next)
        try settings.writeWhileLeased(next)
        guard Scope(try settings.read()) == proposal.after else { throw Failure.stateChanged }
        record.phase = .committed
        let verified = (try? journal.save(record)) != nil
        return Receipt(outcome: .applied, needsJournalVerification: !verified)
    }

    public func latestUndo() throws -> HistoryItem? {
        guard let settings, let journal else { throw Failure.unavailable }
        let lease = try settings.lease()
        defer { withExtendedLifetime(lease) {} }
        let current = Scope(try settings.read())
        return try journal.records().sorted { $0.createdAt > $1.createdAt }.compactMap { stored -> HistoryItem? in
            let record = resolved(stored, against: current, in: journal)
            guard record.phase == .committed || record.phase == .undoing else { return nil }
            return HistoryItem(batchID: record.id, date: record.createdAt)
        }.first
    }

    public func proposeUndo(_ id: String) throws -> Proposal {
        guard let settings, let journal else { throw Failure.unavailable }
        let lease = try settings.lease()
        defer { withExtendedLifetime(lease) {} }
        let current = Scope(try settings.read())
        guard let saved = try journal.read(id) else { throw Failure.undoUnavailable }
        let record = resolved(saved, against: current, in: journal)
        guard record.phase == .committed || record.phase == .undoing else { throw Failure.undoUnavailable }
        guard current == record.imported else { throw Failure.stateChanged }
        return Proposal(batchID: id, before: record.imported, after: record.original, alreadyApplied: false)
    }

    public func undo(_ proposal: Proposal) throws -> Receipt {
        guard let settings, let journal else { throw Failure.unavailable }
        let lease = try settings.lease()
        defer { withExtendedLifetime(lease) {} }
        let original = try settings.read()
        let current = Scope(original)
        guard let saved = try journal.read(proposal.batchID) else { throw Failure.undoUnavailable }
        var record = resolved(saved, against: current, in: journal)
        guard record.phase == .committed || record.phase == .undoing else { throw Failure.undoUnavailable }
        guard current == proposal.before, record.imported == proposal.before, record.original == proposal.after else {
            throw Failure.stateChanged
        }
        record.phase = .undoing
        try journal.save(record)
        var next = original
        proposal.after.installing(in: &next)
        try settings.writeWhileLeased(next)
        guard Scope(try settings.read()) == proposal.after else { throw Failure.stateChanged }
        record.phase = .undone
        let verified = (try? journal.save(record)) != nil
        return Receipt(outcome: .undone, needsJournalVerification: !verified)
    }

    private func resolved(
        _ source: SettingsMigrationRecord<Scope>, against current: Scope, in journal: SettingsMigrationRepository<Scope>
    ) -> SettingsMigrationRecord<Scope> {
        var resolved = source
        switch source.phase {
        case .prepared where current == source.imported: resolved.phase = .committed
        case .undoing where current == source.original: resolved.phase = .undone
        default: return source
        }
        try? journal.save(resolved)
        return resolved
    }
}

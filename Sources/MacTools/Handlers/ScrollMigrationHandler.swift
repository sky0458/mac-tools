#if os(macOS)
import Combine
import Foundation
import MacToolsCore

@MainActor
final class ScrollMigrationHandler: ObservableObject {
    private struct Source: Sendable {
        let preview: ScrollMigrationPreview
        let id: String
    }

    @Published private(set) var preview: ScrollMigrationPreview?
    @Published private(set) var proposal: ScrollMigrationStore.Proposal?
    @Published private(set) var lastImport: ScrollMigrationStore.HistoryItem?
    @Published private(set) var working = false
    @Published private(set) var feedback: String?
    private let store: ScrollMigrationStore
    private let didCommit: () -> Void
    private var source: Source?

    init(store: ScrollMigrationStore, didCommit: @escaping () -> Void) {
        self.store = store
        self.didCommit = didCommit
    }

    func refreshHistory() async {
        if !working { lastImport = try? await store.latestUndo() }
    }

    func inspect(_ url: URL) {
        guard !working else { return }
        source = nil
        preview = nil
        proposal = nil
        working = true
        feedback = nil
        let worker = Task.detached(priority: .userInitiated) {
            let bytes = try MigrationSourceAdapter.file(url, limit: ScrollMigrationPreview.maximumBytes)
            let preview = try ScrollMigrationPreview.inspect(bytes) { serial in
                MigrationSourceAdapter.fingerprint(Data(serial.utf8))
            }
            return Source(preview: preview, id: MigrationSourceAdapter.fingerprint(bytes))
        }
        Task { [weak self] in
            guard let self else { return }
            defer { self.working = false }
            do {
                let source = try await worker.value
                self.source = source
                self.preview = source.preview
                self.proposal = try await self.store.propose(source.preview, id: source.id)
            } catch {
                self.feedback = Self.message(for: error)
            }
        }
    }

    func apply() {
        guard let proposal, proposal.hasChanges, !proposal.alreadyApplied else { return }
        change { [store] in try await store.apply(proposal) }
    }

    func undo(_ batch: String) {
        change { [store] in
            let proposal = try await store.proposeUndo(batch)
            return try await store.undo(proposal)
        }
    }

    private func change(_ write: @escaping @Sendable () async throws -> ScrollMigrationStore.Receipt) {
        guard !working else { return }
        working = true
        feedback = nil
        Task { [weak self] in
            guard let self else { return }
            defer { self.working = false }
            do {
                let receipt = try await write()
                if receipt.outcome != .alreadyApplied { self.didCommit() }
                self.feedback = if receipt.needsJournalVerification { localized("设置已更新，迁移记录等待校验。") }
                else {
                    switch receipt.outcome {
                    case .applied: localized("已导入滚动规则。请前往「滚动」启用并试滚。")
                    case .alreadyApplied: localized("这份滚动偏好已导入。")
                    case .undone: localized("已恢复导入前的滚动设置。")
                    }
                }
            } catch {
                self.feedback = Self.message(for: error)
            }
            self.lastImport = try? await self.store.latestUndo()
            if let source = self.source {
                self.proposal = try? await self.store.propose(source.preview, id: source.id)
            }
        }
    }

    private static func message(for error: any Error) -> String {
        switch error {
        case ScrollMigrationPreview.Failure.unsupportedPreferences: localized("请选择包含 Scroll Reverser 规则的偏好副本。")
        case ScrollMigrationPreview.Failure.invalidPreferences: localized("无法解析这个偏好文件。")
        case ScrollMigrationPreview.Failure.sizeLimit, BoundedFileReader.Failure.sizeLimit: localized("偏好文件超过 2 MiB。")
        case ScrollMigrationStore.Failure.stateChanged: localized("滚动设置已变更。请核对当前设置后重试。")
        case ScrollMigrationStore.Failure.undoUnavailable: localized("这次迁移的撤销记录不可用。")
        case ScrollMigrationStore.Failure.transactionPending: localized("请先处理上次未完成的撤销。")
        default: localized("无法验证这份偏好或迁移记录。")
        }
    }
}
#endif

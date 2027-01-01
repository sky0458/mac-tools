#if os(macOS)
import Combine
import Foundation
import MacToolsCore

@MainActor
final class MigrationHandler: ObservableObject {
    private struct Inspection: Sendable {
        let preview: IceMigrationPreview
        let id: String
    }

    private enum Operation {
        case apply(IceMigrationStore.Proposal)
        case undo(String)
    }

    @Published private(set) var icePreview: IceMigrationPreview?
    @Published private(set) var proposal: IceMigrationStore.Proposal?
    @Published private(set) var lastImport: IceMigrationStore.HistoryItem?
    @Published private(set) var working = false
    @Published private(set) var problem: String?
    @Published private(set) var notice: String?
    @Published private(set) var layoutReview: [IceLayoutReview.Row] = []
    @Published private(set) var reviewingLayout = false
    @Published private(set) var layoutProblem: String?
    private let store: IceMigrationStore
    private let shortcuts: [SettingsShortcutHandler]
    private let didCommit: () -> Void
    private var inspection: Inspection?
    private var work: Task<Void, Never>?
    private var layoutWork: Task<Void, Never>?

    init(store: IceMigrationStore, shortcuts: [SettingsShortcutHandler], didCommit: @escaping () -> Void) {
        self.store = store
        self.shortcuts = shortcuts
        self.didCommit = didCommit
    }

    func refreshHistory() async {
        if !working { lastImport = try? await store.latestUndo() }
    }

    func inspectIce(_ url: URL) {
        guard !working else { return }
        work?.cancel()
        layoutWork?.cancel()
        layoutWork = nil
        layoutReview = []
        layoutProblem = nil
        reviewingLayout = false
        working = true
        problem = nil
        notice = nil
        icePreview = nil
        proposal = nil
        inspection = nil
        let worker = Task.detached(priority: .userInitiated) {
            let contents = try MigrationSourceAdapter.file(url, limit: IceMigrationPreview.maximumBytes)
            try Task.checkCancellation()
            let preview = try IceMigrationPreview.inspect(contents)
            let id = MigrationSourceAdapter.fingerprint(contents)
            return Inspection(preview: preview, id: id)
        }
        work = Task { [weak self] in
            let result = await withTaskCancellationHandler { await worker.result } onCancel: { worker.cancel() }
            guard let self, !Task.isCancelled else { return }
            switch result {
            case .success(let inspection):
                self.inspection = inspection
                self.icePreview = inspection.preview
                do {
                    let proposal = try await self.store.propose(inspection.preview, id: inspection.id)
                    guard !Task.isCancelled else { return }
                    self.proposal = proposal
                } catch {
                    guard !Task.isCancelled else { return }
                    self.problem = self.previewMessage(error)
                }
            case .failure(let error): self.problem = self.previewMessage(error)
            }
            self.work = nil
            self.working = false
        }
    }

    func reviewLayout() {
        guard !working, !reviewingLayout, let inspection, !inspection.preview.layoutHints.isEmpty else { return }
        reviewingLayout = true
        layoutProblem = nil
        layoutReview = []
        layoutWork = Task { [weak self] in
            let inventory = await MenuBarInventoryAdapter().inventory()
            guard let self, !Task.isCancelled, self.inspection?.id == inspection.id else { return }
            reviewingLayout = false
            layoutWork = nil
            if let inventory {
                layoutReview = IceLayoutReview.compare(inspection.preview.layoutHints, with: inventory)
            } else {
                layoutProblem = localized("无法读取窗口元数据，可稍后刷新。")
            }
        }
    }

    func applyIce() {
        guard let proposal, proposal.hasChanges, !proposal.alreadyApplied else { return }
        change(.apply(proposal))
    }

    func undoIce(_ id: String) { change(.undo(id)) }

    private func change(_ operation: Operation) {
        guard !working else { return }
        working = true
        problem = nil
        notice = nil
        work = Task { [weak self] in
            guard let self else { return }
            var reservations: [(SettingsShortcutHandler, SettingsShortcutHandler.Prepared)] = []
            var committed = false
            defer {
                if !committed {
                    for (binding, prepared) in reservations { binding.discard(prepared) }
                }
                self.working = false
                self.work = nil
            }
            do {
                let proposal: IceMigrationStore.Proposal
                switch operation {
                case .apply(let pending): proposal = pending
                case .undo(let id): proposal = try await self.store.proposeUndo(id)
                }
                for action in IceMigrationPreview.Action.allCases
                    where proposal.before.shortcut(for: action) != proposal.after.shortcut(for: action)
                {
                    guard let handler = self.shortcuts.first(where: { $0.action == action.destination }) else {
                        throw IceMigrationStore.Failure.unavailable
                    }
                    reservations.append((handler, try handler.prepare(proposal.after.shortcut(for: action))))
                }
                let receipt: IceMigrationStore.Receipt
                switch operation {
                case .apply: receipt = try await self.store.apply(proposal)
                case .undo: receipt = try await self.store.undo(proposal)
                }
                if receipt.outcome != .alreadyApplied {
                    for (binding, prepared) in reservations { binding.activate(prepared) }
                    committed = true
                    self.didCommit()
                }
                switch receipt.outcome {
                case .applied: self.notice = localized("已导入 Ice 设置。")
                case .alreadyApplied: self.notice = localized("这份 Ice 偏好已导入。")
                case .undone: self.notice = localized("已撤销 Ice 导入。")
                }
                if receipt.needsJournalVerification { self.notice = localized("设置已更新，迁移记录等待校验。") }
            } catch {
                self.problem = self.previewMessage(error)
            }
            self.lastImport = try? await self.store.latestUndo()
            if let inspection = self.inspection {
                self.proposal = try? await self.store.propose(inspection.preview, id: inspection.id)
            }
        }
    }

    private func previewMessage(_ error: any Error) -> String {
        switch error {
        case IceMigrationPreview.Failure.invalidPreferences:
            return localized("无法解析这个偏好文件。")
        case IceMigrationPreview.Failure.unsupportedPreferences:
            return localized("请选择包含 Ice 配置的偏好副本。")
        case IceMigrationPreview.Failure.sizeLimit, BoundedFileReader.Failure.sizeLimit:
            return localized("文件超过 Ice 偏好的 2 MiB 限制。")
        case IceMigrationStore.Failure.stateChanged:
            return localized("菜单栏设置已发生变化，请核对当前设置和导入预览。")
        case IceMigrationStore.Failure.transactionPending:
            return localized("迁移记录中有待完成的撤销，请先处理该记录。")
        case IceMigrationStore.Failure.noChanges:
            return localized("当前菜单栏设置已与预览一致。")
        case IceMigrationStore.Failure.undoUnavailable:
            return localized("当前迁移记录无法撤销。")
        case IceMigrationStore.Failure.unavailable, IceMigrationStore.Failure.invalidBatch, ExclusiveFileLease.Failure.occupied:
            return localized("无法验证迁移记录，请稍后重试。")
        default:
            if let conflict = error as? GlobalShortcutAdapter.Conflict {
                return localized("快捷键已用于「%@」，请先处理冲突。", conflict.title)
            }
            if error is GlobalShortcutAdapter.RegistrationError {
                return localized("系统拒绝注册导入的快捷键，请核对已占用的组合。")
            }
            return localized("无法读取所选文件，请检查文件位置。")
        }
    }
}
#endif

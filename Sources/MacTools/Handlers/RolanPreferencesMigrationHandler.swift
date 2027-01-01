#if os(macOS)
import Combine
import Foundation
import MacToolsCore

@MainActor
final class RolanPreferencesMigrationHandler: ObservableObject {
    private enum ShortcutOperation { case apply(RolanShortcutMigrationStore.Proposal), undo(String) }

    @Published private(set) var source: RolanMigrationPreview.Preferences?
    @Published private(set) var panelProposal: LauncherRolanImportProposal?
    @Published private(set) var shortcutProposal: RolanShortcutMigrationStore.Proposal?
    @Published private(set) var lastShortcutImport: RolanShortcutMigrationStore.HistoryItem?
    @Published private(set) var working = false
    @Published private(set) var feedback: String?
    private let launcher: LauncherHandler
    private let shortcut: SettingsShortcutHandler
    private let shortcutStore: RolanShortcutMigrationStore
    private var batchID: String?

    init(launcher: LauncherHandler, shortcut: SettingsShortcutHandler, shortcutStore: RolanShortcutMigrationStore) {
        self.launcher = launcher
        self.shortcut = shortcut
        self.shortcutStore = shortcutStore
    }

    func refreshShortcutHistory() async { lastShortcutImport = try? await shortcutStore.latestUndo() }

    func refreshPanelPreview() async {
        if let source, let batchID {
            panelProposal = try? await launcher.previewRolanImport([], batch: batchID, preferences: source)
        }
    }

    func inspect(_ url: URL) {
        guard !working else { return }
        working = true
        feedback = nil
        let worker = Task.detached(priority: .userInitiated) {
            let data = try MigrationSourceAdapter.file(url, limit: RolanMigrationPreview.maximumBytes)
            return try (RolanMigrationPreview.settings(data), MigrationSourceAdapter.fingerprint(data))
        }
        Task { [weak self] in
            guard let self else { return }
            defer { self.working = false }
            do {
                let (settings, batch) = try await worker.value
                try await self.stageSettings(settings, batch: batch)
            } catch {
                self.feedback = localized("无法读取可导入的 Rolan 设置。")
            }
        }
    }

    func stage(_ settings: RolanMigrationPreview.Preferences, batch: String) async {
        guard !working else { return }
        working = true
        feedback = nil
        defer { working = false }
        do { try await stageSettings(settings, batch: batch) }
        catch { feedback = localized("无法核对当前启动器设置。") }
    }

    func applyPanel() {
        guard !working, let panelProposal, panelProposal.hasChanges else { return }
        working = true
        feedback = nil
        let started = launcher.mergeRolanImport(panelProposal) { [weak self] success in
            Task { [weak self] in
                guard let self else { return }
                defer { self.working = false }
                self.feedback = success ? localized("已导入启动器面板设置。") : self.launcher.problem
                await self.refreshPanelPreview()
            }
        }
        if !started {
            working = false
            feedback = localized("启动器正在保存，请稍后重试。")
        }
    }

    func applyShortcut() {
        guard let shortcutProposal, shortcutProposal.hasChanges, !shortcutProposal.alreadyApplied else { return }
        changeShortcut(.apply(shortcutProposal))
    }

    func undoShortcut(_ id: String) { changeShortcut(.undo(id)) }

    private func changeShortcut(_ operation: ShortcutOperation) {
        guard !working else { return }
        working = true
        feedback = nil
        Task { [weak self] in
            guard let self else { return }
            var prepared: SettingsShortcutHandler.Prepared?
            defer {
                if let prepared { self.shortcut.discard(prepared) }
                self.working = false
            }
            do {
                let proposal: RolanShortcutMigrationStore.Proposal
                switch operation {
                case .apply(let selected): proposal = selected
                case .undo(let id): proposal = try await self.shortcutStore.proposeUndo(id)
                }
                prepared = try self.shortcut.prepare(proposal.after.effectiveShortcut)
                let receipt: RolanShortcutMigrationStore.Receipt
                switch operation {
                case .apply: receipt = try await self.shortcutStore.apply(proposal)
                case .undo: receipt = try await self.shortcutStore.undo(proposal)
                }
                if receipt.outcome != .alreadyApplied, let candidate = prepared {
                    self.shortcut.activate(candidate)
                    prepared = nil
                }
                self.feedback = if receipt.needsJournalVerification { localized("快捷键已更新，迁移记录等待校验。") }
                else { receipt.outcome == .undone ? localized("已恢复导入前的呼出键。") : localized("已导入启动器呼出键。") }
            } catch let conflict as GlobalShortcutAdapter.Conflict {
                self.feedback = localized("快捷键已用于「%@」。", conflict.title)
            } catch is GlobalShortcutAdapter.RegistrationError {
                self.feedback = localized("系统未注册呼出键，请检查占用。")
            } catch {
                self.feedback = localized("呼出键设置已变化或无法验证，请重新预览。")
            }
            await self.refreshShortcutHistory()
            if let binding = self.source?.shortcut, let batch = self.batchID {
                self.shortcutProposal = try? await self.shortcutStore.propose(binding, id: batch)
            }
        }
    }

    private func stageSettings(_ settings: RolanMigrationPreview.Preferences, batch: String) async throws {
        source = settings
        batchID = batch
        panelProposal = nil
        shortcutProposal = nil
        panelProposal = try await launcher.previewRolanImport([], batch: batch, preferences: settings)
        if let binding = settings.shortcut { shortcutProposal = try await shortcutStore.propose(binding, id: batch) }
    }
}
#endif

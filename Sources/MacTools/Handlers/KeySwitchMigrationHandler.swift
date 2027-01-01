#if os(macOS)
import Combine
import Foundation
import MacToolsCore

@MainActor
final class KeySwitchMigrationHandler: ObservableObject {
    private struct Source: Sendable {
        let preview: KeySwitchMigrationPreview
        let id: String
    }

    private enum Operation {
        case apply(KeySwitchMigrationStore.Proposal), undo(String)
    }

    @Published private(set) var preview: KeySwitchMigrationPreview?
    @Published private(set) var proposal: KeySwitchMigrationStore.Proposal?
    @Published private(set) var lastImport: KeySwitchMigrationStore.HistoryItem?
    @Published private(set) var working = false
    @Published private(set) var feedback: String?
    private let store: KeySwitchMigrationStore
    private let shortcuts: [SettingsShortcutHandler]
    private let commands: KeyboardCommandHandler
    private var source: Source?

    init(store: KeySwitchMigrationStore, shortcuts: [SettingsShortcutHandler], commands: KeyboardCommandHandler) {
        self.store = store
        self.shortcuts = shortcuts
        self.commands = commands
    }

    func refreshHistory() async {
        if !working { lastImport = try? await store.latestUndo() }
    }

    func inspect(_ url: URL, remote: Bool = false) {
        guard !working else { return }
        working = true
        feedback = nil
        source = nil
        preview = nil
        proposal = nil
        let worker = Task.detached(priority: .userInitiated) {
            if remote {
                var bytes = try MigrationSourceAdapter.file(url, limit: KeySwitchMigrationPreview.maximumBytes)
                let preview = try KeySwitchMigrationPreview.remotePreferences(bytes)
                bytes.append(2)
                return Source(preview: preview, id: MigrationSourceAdapter.fingerprint(bytes))
            }
            let input = try MigrationSourceAdapter.keySwitch(url)
            let preview = if input.isJSON {
                try KeySwitchMigrationPreview.physicalConfiguration(input.bytes, hasRecovery: input.hasRecovery)
            } else {
                try KeySwitchMigrationPreview.physicalPreferences(input.bytes, hasRecovery: input.hasRecovery)
            }
            var identity = input.bytes
            identity.append(input.hasRecovery ? 1 : 0)
            return Source(preview: preview, id: MigrationSourceAdapter.fingerprint(identity))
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
        change(.apply(proposal))
    }

    func undo(_ batch: String) { change(.undo(batch)) }

    private func change(_ operation: Operation) {
        guard !working else { return }
        guard commands.reserveForMigration() else {
            feedback = localized("请先恢复键盘默认，再导入或撤销设置。")
            return
        }
        working = true
        feedback = nil
        Task { [weak self] in
            guard let self else { return }
            var reserved: [(SettingsShortcutHandler, SettingsShortcutHandler.Prepared)] = []
            var committed = false
            var reselectDevice = false
            defer {
                if !committed {
                    for (binding, preparation) in reserved { binding.discard(preparation) }
                }
                self.commands.finishMigration(reload: committed, reselectDevice: reselectDevice)
                self.working = false
            }
            do {
                let proposal: KeySwitchMigrationStore.Proposal
                switch operation {
                case .apply(let selected):
                    proposal = selected
                    reselectDevice = self.source?.preview.remote == nil
                case .undo(let id):
                    proposal = try await self.store.proposeUndo(id)
                    let previous = proposal.before.keyboard ?? KeyboardPreferences()
                    let restored = proposal.after.keyboard ?? KeyboardPreferences()
                    reselectDevice = previous.swapLeft != restored.swapLeft || previous.swapRight != restored.swapRight
                }
                for binding in self.shortcuts {
                    let next = proposal.after.shortcut(for: binding.action)
                    guard proposal.before.shortcut(for: binding.action) != next else { continue }
                    reserved.append((binding, try binding.prepare(next)))
                }
                let receipt: KeySwitchMigrationStore.Receipt
                switch operation {
                case .apply: receipt = try await self.store.apply(proposal)
                case .undo: receipt = try await self.store.undo(proposal)
                }
                if receipt.outcome != .alreadyApplied {
                    for (binding, preparation) in reserved { binding.activate(preparation) }
                    committed = true
                }
                self.feedback = if receipt.needsJournalVerification { localized("设置已更新，迁移记录等待校验。") }
                else {
                    switch receipt.outcome {
                    case .applied:
                        reselectDevice ? localized("已导入 KeySwitch 设置。请在「键盘」重新选择外接设备。")
                            : localized("已导入会话设置。请在「键盘」核对配置后启用。")
                    case .alreadyApplied: localized("这份 KeySwitch 配置已导入。")
                    case .undone: localized("已恢复导入前的键盘设置。")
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
        case KeySwitchMigrationPreview.Failure.invalidConfiguration:
            return localized("配置损坏或包含无效的方案。")
        case KeySwitchMigrationPreview.Failure.unsupportedConfiguration:
            return localized("请选择与入口对应的 KeySwitch 偏好、配置 JSON 或备份目录。")
        case KeySwitchMigrationPreview.Failure.sizeLimit, BoundedFileReader.Failure.sizeLimit:
            return localized("配置文件超过 2 MiB。")
        case KeySwitchMigrationStore.Failure.stateChanged:
            return localized("键盘设置已变化，请核对当前设置和导入预览。")
        case KeySwitchMigrationStore.Failure.undoUnavailable:
            return localized("当前迁移记录无法撤销。")
        default:
            if let conflict = error as? GlobalShortcutAdapter.Conflict {
                return localized("快捷键已用于「%@」。", conflict.title)
            }
            if error is GlobalShortcutAdapter.RegistrationError { return localized("系统未注册导入的快捷键，请检查占用。") }
            return localized("无法验证所选文件或迁移记录。")
        }
    }
}
#endif

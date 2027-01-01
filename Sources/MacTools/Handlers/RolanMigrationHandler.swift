#if os(macOS)
import Combine
import Foundation
import MacToolsCore

/// Reads an explicitly chosen launcher export and publishes its preview.
@MainActor
final class RolanMigrationHandler: ObservableObject {
    private struct Source: Sendable {
        let preview: RolanMigrationPreview
        let groups: [LauncherGroup]
        let batchID: String
    }

    @Published private(set) var preview: RolanMigrationPreview?
    @Published private(set) var proposal: LauncherRolanImportProposal?
    @Published private(set) var working = false
    @Published private(set) var problem: String?
    @Published private(set) var notice: String?
    @Published private(set) var unmatchedIcons: Int?
    let launcher: LauncherHandler
    let preferences: RolanPreferencesMigrationHandler
    private var source: Source?
    private var stagedIcons: [String: LauncherCustomIcon] = [:]

    init(launcher: LauncherHandler, preferences: RolanPreferencesMigrationHandler) {
        self.launcher = launcher
        self.preferences = preferences
    }

    func inspect(_ url: URL) {
        guard !working, !preferences.working else { return }
        working = true
        problem = nil
        notice = nil
        preview = nil
        proposal = nil
        source = nil
        stagedIcons = [:]
        unmatchedIcons = nil
        let worker = Task.detached(priority: .userInitiated) {
            let raw = try MigrationSourceAdapter.file(url, limit: RolanMigrationPreview.maximumBytes)
            let preview = if url.pathExtension.lowercased() == "csv" {
                try RolanMigrationPreview.csv(raw)
            } else {
                try RolanMigrationPreview.json(raw)
            }
            let batch = MigrationSourceAdapter.fingerprint(raw)
            let groups = try LauncherTargetSystem().prepareRolanImport(preview, batch: batch)
            return Source(preview: preview, groups: groups, batchID: batch)
        }
        Task { [weak self] in
            guard let self else { return }
            defer { self.working = false }
            do {
                let source = try await worker.value
                self.source = source
                self.preview = source.preview
                self.proposal = try await self.launcher.previewRolanImport(source.groups, batch: source.batchID)
                if let settings = source.preview.preferences { await self.preferences.stage(settings, batch: source.batchID) }
            } catch {
                self.problem = switch error {
                case RolanMigrationPreview.Failure.invalidDocument: localized("无法读取 Rolan 数据或导出 JSON。")
                case RolanMigrationPreview.Failure.unsupportedVersion: localized("当前支持 Rolan 的 v1 数据。")
                case RolanMigrationPreview.Failure.invalidCSV: localized("CSV 编码或引号格式有误。")
                case RolanMigrationPreview.Failure.sizeLimit, BoundedFileReader.Failure.sizeLimit: localized("所选文件超过 16 MiB。")
                case LauncherLibrary.Failure.libraryChanged: localized("项目库已变化。请在「启动器」刷新后重试。")
                default: localized("无法读取所选文件。")
                }
            }
        }
    }

    func inspectIcons(_ directory: URL) {
        guard !working, !preferences.working, let source, source.preview.customIconCount > 0 else { return }
        working = true
        problem = nil
        notice = nil
        let worker = Task.detached(priority: .userInitiated) {
            try LauncherCustomIconAdapter.inspect(directory, preview: source.preview, batch: source.batchID)
        }
        Task { [weak self] in
            guard let self else { return }
            defer { self.working = false }
            do {
                let icons = try await worker.value
                let proposal = try await self.launcher.previewRolanImport(source.groups, batch: source.batchID, icons: icons.assets)
                self.stagedIcons = icons.assets
                self.unmatchedIcons = icons.skipped
                self.proposal = proposal
            } catch {
                self.problem = localized("无法核对所选图标目录。")
            }
        }
    }

    func apply() {
        guard !working, !preferences.working, let source, let proposal, proposal.hasChanges else { return }
        working = true
        problem = nil
        notice = nil
        let started = launcher.mergeRolanImport(proposal) { [weak self] success in
            Task { [weak self] in
                guard let self else { return }
                defer { self.working = false }
                if success {
                    let identifiers = Set(source.groups.flatMap(\.items).map(\.id))
                    let conflicts = self.launcher.shortcutProblems.keys.filter(identifiers.contains).count
                    if proposal.addedItems == 0, proposal.addedIcons > 0 { self.notice = localized("已导入 %@ 个项目图标。", proposal.addedIcons.formatted()) }
                    else {
                        self.notice = conflicts == 0 ? localized("已导入启动器项目。") : localized("已导入项目，有 %@ 个快捷键需要重新录制。", conflicts.formatted())
                    }
                    self.stagedIcons = [:]
                } else {
                    self.problem = self.launcher.problem ?? localized("无法验证导入前的快照。")
                }
                self.proposal = try? await self.launcher.previewRolanImport(source.groups, batch: source.batchID, icons: self.stagedIcons)
                if success { await self.preferences.refreshPanelPreview() }
            }
        }
        if !started {
            working = false
            problem = localized("启动器正在保存，请稍后重试。")
        }
    }
}
#endif

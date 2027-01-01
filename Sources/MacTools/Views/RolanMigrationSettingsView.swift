#if os(macOS)
import AppKit
import MacToolsCore
import SwiftUI
import UniformTypeIdentifiers

struct RolanMigrationSettingsView: View {
    @ObservedObject var migration: RolanMigrationHandler
    @ObservedObject private var preferences: RolanPreferencesMigrationHandler
    @State private var snapshots = false

    init(migration: RolanMigrationHandler) {
        self.migration = migration
        preferences = migration.preferences
    }

    var body: some View {
        Form {
            Section("Rolan") {
                Button(localized("选择 JSON 或 CSV…")) {
                    if let url = MigrationSourcePicker.choose(types: [.json, .commaSeparatedText], directories: false,
                                                             prompt: localized("预览启动器项目")) {
                        migration.inspect(url)
                    }
                }
                .disabled(migration.working || preferences.working)
                if migration.working { ProgressView().controlSize(.small) }
                if let problem = migration.problem { Text(problem).foregroundStyle(.secondary) }
                if let notice = migration.notice { Text(notice).foregroundStyle(.secondary) }
                Button(localized("查看启动器快照…")) { snapshots = true }.disabled(migration.working)
            }
            if let preview = migration.preview {
                Section(localized("导入预览")) {
                    LabeledContent(localized("来源格式"), value: format(preview.format))
                    LabeledContent(localized("项目"), value: localized("%@ 项", preview.itemCount.formatted()))
                    if preview.skippedRows > 0 { LabeledContent(localized("跳过的记录"), value: localized("%@ 条", preview.skippedRows.formatted())) }
                    if preview.customIconCount > 0 {
                        LabeledContent(localized("自定义图标引用"), value: localized("%@ 项", preview.customIconCount.formatted()))
                        Button(localized("选择 Rolan 图标目录…")) {
                            if let directory = MigrationSourcePicker.directory(prompt: localized("核对图标")) {
                                migration.inspectIcons(directory)
                            }
                        }.disabled(migration.working || preferences.working)
                        if let skipped = migration.unmatchedIcons, skipped > 0 {
                            LabeledContent(localized("未找到或无法读取的图标"), value: localized("%@ 项", skipped.formatted()))
                        }
                    }
                    ForEach(preview.issues, id: \.rawValue) { Text(label($0)).foregroundStyle(.secondary) }
                    if let proposal = migration.proposal {
                        LabeledContent(localized("待加入"), value: localized("%@ 组 · %@ 项", proposal.addedGroups.formatted(), proposal.addedItems.formatted()))
                        if proposal.needsLocation > 0 {
                            LabeledContent(localized("需要重新定位"), value: localized("%@ 项", proposal.needsLocation.formatted()))
                        }
                        if proposal.hasChanges {
                            if proposal.addedIcons > 0 { LabeledContent(localized("待应用图标"), value: localized("%@ 项", proposal.addedIcons.formatted())) }
                            let iconsOnly = proposal.addedItems == 0 && proposal.addedIcons > 0
                            Button(iconsOnly ? localized("导入已匹配图标…") : localized("合并到启动器…"), action: confirmImport)
                                .disabled(migration.working || preferences.working)
                        } else {
                            Text(localized("项目库中已包含可导入的记录。"))
                        }
                    }
                }
                if !preview.groups.isEmpty {
                    Section(localized("分组")) {
                        ForEach(preview.groups) { group in
                            LabeledContent(group.name, value: localized("%@ 项", group.items.count.formatted()))
                        }
                    }
                }

            }
            RolanPreferencesMigrationSections(migration: preferences)
                .disabled(migration.working)
        }
        .formStyle(.grouped)
        .sheet(isPresented: $snapshots) { LauncherSnapshotsSheet(launcher: migration.launcher) }
    }

    private func confirmImport() {
        let alert = NSAlert()
        if migration.proposal?.addedItems == 0, (migration.proposal?.addedIcons ?? 0) > 0 {
            alert.messageText = localized("导入这些项目图标？")
            alert.informativeText = localized("应用会先创建项目库快照，再保存已核对的图标。")
        } else {
            alert.messageText = localized("将这些记录加入启动器？")
            alert.informativeText = localized("导入前会创建项目库快照。导入的脚本和系统操作需在启动器逐项核验。")
        }
        alert.addButton(withTitle: localized("导入"))
        alert.addButton(withTitle: localized("取消"))
        if alert.runModal() == .alertFirstButtonReturn { migration.apply() }
    }

    private func format(_ value: RolanMigrationPreview.Format) -> String {
        switch value {
        case .library: localized("Rolan v1 数据")
        case .export: localized("Rolan v1 导出")
        case .csv: "CSV"
        }
    }

    private func label(_ issue: RolanMigrationPreview.Issue) -> String {
        switch issue {
        case .invalidRows: localized("部分记录格式或目标类型无法识别。")
        case .duplicateIDs: localized("部分记录标识重复。")
        case .limitReached: localized("已达单次预览的记录上限。")
        case .unresolvedTargets: localized("部分目标需要在 Mac 上重新定位。")
        case .invalidMetadata: localized("部分快捷键、书签或图标需要复核。")
        case .advancedSettings: localized("旧外观、贴边和隐私锁设置需在对应版本配置。")
        }
    }
}
#endif

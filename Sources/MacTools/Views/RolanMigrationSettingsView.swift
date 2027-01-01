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
                Button("选择 JSON 或 CSV…") {
                    if let url = MigrationSourcePicker.choose(types: [.json, .commaSeparatedText], directories: false,
                                                             prompt: "预览启动器项目") {
                        migration.inspect(url)
                    }
                }
                .disabled(migration.working || preferences.working)
                if migration.working { ProgressView().controlSize(.small) }
                if let problem = migration.problem { Text(problem).foregroundStyle(.secondary) }
                if let notice = migration.notice { Text(notice).foregroundStyle(.secondary) }
                Button("查看启动器快照…") { snapshots = true }.disabled(migration.working)
            }
            if let preview = migration.preview {
                Section("导入预览") {
                    LabeledContent("来源格式", value: format(preview.format))
                    LabeledContent("项目", value: "\(preview.itemCount) 项")
                    if preview.skippedRows > 0 { LabeledContent("跳过的记录", value: "\(preview.skippedRows) 条") }
                    if preview.customIconCount > 0 {
                        LabeledContent("自定义图标引用", value: "\(preview.customIconCount) 项")
                        Button("选择 Rolan 图标目录…") {
                            if let directory = MigrationSourcePicker.directory(prompt: "核对图标") {
                                migration.inspectIcons(directory)
                            }
                        }.disabled(migration.working || preferences.working)
                        if let skipped = migration.unmatchedIcons, skipped > 0 {
                            LabeledContent("未找到或无法读取的图标", value: "\(skipped) 项")
                        }
                    }
                    ForEach(preview.issues, id: \.rawValue) { Text(label($0)).foregroundStyle(.secondary) }
                    if let proposal = migration.proposal {
                        LabeledContent("待加入", value: "\(proposal.addedGroups) 组 · \(proposal.addedItems) 项")
                        if proposal.needsLocation > 0 {
                            LabeledContent("需要重新定位", value: "\(proposal.needsLocation) 项")
                        }
                        if proposal.hasChanges {
                            if proposal.addedIcons > 0 { LabeledContent("待应用图标", value: "\(proposal.addedIcons) 项") }
                            let iconsOnly = proposal.addedItems == 0 && proposal.addedIcons > 0
                            Button(iconsOnly ? "导入已匹配图标…" : "合并到启动器…", action: confirmImport)
                                .disabled(migration.working || preferences.working)
                        } else {
                            Text("项目库中已包含可导入的记录。")
                        }
                    }
                }
                if !preview.groups.isEmpty {
                    Section("分组") {
                        ForEach(preview.groups) { group in
                            LabeledContent(group.name, value: "\(group.items.count) 项")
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
            alert.messageText = "导入这些项目图标？"
            alert.informativeText = "应用会先创建项目库快照，再保存已核对的图标。"
        } else {
            alert.messageText = "将这些记录加入启动器？"
            alert.informativeText = "导入前会创建项目库快照。导入的脚本和系统操作需在启动器逐项核验。"
        }
        alert.addButton(withTitle: "导入")
        alert.addButton(withTitle: "取消")
        if alert.runModal() == .alertFirstButtonReturn { migration.apply() }
    }

    private func format(_ value: RolanMigrationPreview.Format) -> String {
        switch value {
        case .library: "Rolan v1 数据"
        case .export: "Rolan v1 导出"
        case .csv: "CSV"
        }
    }

    private func label(_ issue: RolanMigrationPreview.Issue) -> String {
        switch issue {
        case .invalidRows: "部分记录格式或目标类型无法识别。"
        case .duplicateIDs: "部分记录标识重复。"
        case .limitReached: "已达单次预览的记录上限。"
        case .unresolvedTargets: "部分目标需要在 Mac 上重新定位。"
        case .invalidMetadata: "部分快捷键、书签或图标需要复核。"
        case .advancedSettings: "旧外观、贴边和隐私锁设置需在对应版本配置。"
        }
    }
}
#endif

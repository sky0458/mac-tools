#if os(macOS)
import AppKit
import MacToolsCore
import SwiftUI

struct NotesWorkspaceImportSettingsView: View {
    @ObservedObject var migration: NotesWorkspaceImportHandler

    var body: some View {
        Form {
            Section("PA 便签") {
                Button("选择工作区或备份目录…") {
                    if let directory = MigrationSourcePicker.directory(prompt: "预览便签") { migration.inspect(directory) }
                }.disabled(migration.working)
                Button("选择 Markdown 文件…") { migration.inspectMarkdown(MigrationSourcePicker.markdownFiles()) }
                    .disabled(migration.working)
                if migration.canPreviewAlternateMarkdown {
                    Button("预览此工作区的 Markdown 副本", action: migration.inspectAlternateMarkdown)
                        .disabled(migration.working)
                }
                if migration.working { ProgressView().controlSize(.small) }
                if let feedback = migration.feedback { Text(feedback).foregroundStyle(.secondary) }
            }
            if let preview = migration.preview {
                Section("导入预览") {
                    LabeledContent("工作区", value: preview.name)
                    LabeledContent("分组与便签", value: "\(preview.groupCount) 组 · \(preview.noteCount) 张")
                    if preview.openCount > 0 { LabeledContent("可继续显示", value: "\(preview.openCount) 张") }
                    if preview.trashCount > 0 { LabeledContent("回收区", value: "\(preview.trashCount) 张") }
                    if preview.assetCount > 0 { LabeledContent("本地图像", value: "\(preview.assetCount) 张") }
                    if preview.missingImages > 0 { LabeledContent("待定位的图片", value: "\(preview.missingImages) 张") }
                    if preview.skippedNotes > 0 { LabeledContent("无法读取的便签", value: "\(preview.skippedNotes) 张") }
                    if preview.skippedFiles > 0 { LabeledContent("跳过的文件或引用", value: "\(preview.skippedFiles) 项") }
                    if preview.recoveryCount > 0 { LabeledContent("恢复文件", value: "\(preview.recoveryCount) 项") }
                    if preview.hasLegacyWorkspaceIdentity {
                        Button("选择旧版恢复目录…") {
                            if let directory = MigrationSourcePicker.directory(prompt: "核对旧恢复稿") {
                                migration.inspectRecovery(directory)
                            }
                        }.disabled(migration.working)
                    }
                    if let recovery = migration.recovery {
                        LabeledContent("匹配的旧恢复稿", value: "\(recovery.differentDrafts) 份")
                        if recovery.identicalDrafts > 0 {
                            LabeledContent("与正文相同", value: "\(recovery.identicalDrafts) 份")
                        }
                        if recovery.skippedFiles > 0 {
                            LabeledContent("无法配对的恢复稿", value: "\(recovery.skippedFiles) 份")
                        }
                    }
                    if preview.hasDuplicate {
                        Text("本机已有同一工作区。")
                        Button("使用现有工作区") { migration.apply(.keepExisting) }.disabled(migration.working)
                        Button("导入为副本…") { confirm(.copy) }.disabled(migration.working)
                        Button("预览合并") { migration.previewMerge() }.disabled(migration.working)
                    } else {
                        Button("导入工作区…") { confirm(.importWorkspace) }.disabled(migration.working)
                    }
                    Button("取消预览", action: migration.cancelPreview).disabled(migration.working)
                }
            }
            if let merge = migration.merge {
                Section("合并预览") {
                    LabeledContent("合并后便签", value: "\(merge.noteCount) 张")
                    LabeledContent("新增", value: "\(merge.addedGroups) 组 · \(merge.addedNotes) 张便签 · \(merge.addedImages) 张图片")
                    if merge.duplicateNotes > 0 {
                        LabeledContent("保留本机的同一便签", value: "\(merge.duplicateNotes) 张")
                    }
                    Button("合并到新工作区…", action: confirmMerge).disabled(migration.working)
                }
            }
            if let result = migration.receipt {
                Section(result.reusedExisting ? "现有工作区" : "已导入") {
                    Text(result.name)
                    Button("在便签中打开", action: migration.openWorkspace)
                }
            }
            if let recent = migration.recentCopy {
                Section("最近导入的工作区") {
                    LabeledContent(recent.name) { Text(recent.date, format: .dateTime.year().month().day()) }
                    Button("撤销这次导入…") { confirmUndo(recent) }.disabled(migration.working)
                }
            }
            if let reverted = migration.revertedCopy {
                Section("撤销的工作区") {
                    Button("在访达中查看") { NSWorkspace.shared.activateFileViewerSelecting([reverted]) }
                }
            }
        }
        .formStyle(.grouped)
        .task { await migration.refreshRecentCopy() }
    }

    private func confirm(_ destination: NotesWorkspaceImportStore.Destination) {
        let alert = NSAlert()
        alert.messageText = "导入这个便签工作区？"
        alert.informativeText = "工作区将复制到本机。完成后可在便签中打开。"
        alert.addButton(withTitle: "导入")
        alert.addButton(withTitle: "取消")
        if alert.runModal() == .alertFirstButtonReturn { migration.apply(destination) }
    }

    private func confirmMerge() {
        let alert = NSAlert()
        alert.messageText = "将这些便签合并到新工作区？"
        alert.informativeText = "合并副本保存当前工作区的便签，并补入备份中新增的项目。"
        alert.addButton(withTitle: "创建合并副本")
        alert.addButton(withTitle: "取消")
        if alert.runModal() == .alertFirstButtonReturn { migration.applyMerge() }
    }

    private func confirmUndo(_ copy: NotesWorkspaceImportStore.RecentCopy) {
        let alert = NSAlert()
        alert.messageText = "撤销「\(copy.name)」的导入？"
        alert.informativeText = "应用会把这个工作区及其内容移到本机恢复区。"
        alert.addButton(withTitle: "撤销导入")
        alert.addButton(withTitle: "取消")
        if alert.runModal() == .alertFirstButtonReturn { migration.undo(copy.id) }
    }
}
#endif

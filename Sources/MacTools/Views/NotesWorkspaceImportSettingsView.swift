#if os(macOS)
import AppKit
import MacToolsCore
import SwiftUI

struct NotesWorkspaceImportSettingsView: View {
    @ObservedObject var migration: NotesWorkspaceImportHandler

    var body: some View {
        Form {
            Section(localized("PA 便签")) {
                Button(localized("选择工作区或备份目录…")) {
                    if let directory = MigrationSourcePicker.directory(prompt: localized("预览便签")) { migration.inspect(directory) }
                }.disabled(migration.working)
                Button(localized("选择 Markdown 文件…")) { migration.inspectMarkdown(MigrationSourcePicker.markdownFiles()) }
                    .disabled(migration.working)
                if migration.canPreviewAlternateMarkdown {
                    Button(localized("预览此工作区的 Markdown 副本"), action: migration.inspectAlternateMarkdown)
                        .disabled(migration.working)
                }
                if migration.working { ProgressView().controlSize(.small) }
                if let feedback = migration.feedback { Text(feedback).foregroundStyle(.secondary) }
            }
            if let preview = migration.preview {
                Section(localized("导入预览")) {
                    LabeledContent(localized("工作区"), value: preview.name)
                    LabeledContent(localized("分组与便签"), value: localized("%@ 组 · %@ 张", preview.groupCount.formatted(), preview.noteCount.formatted()))
                    if preview.openCount > 0 { LabeledContent(localized("可继续显示"), value: localized("%@ 张", preview.openCount.formatted())) }
                    if preview.trashCount > 0 { LabeledContent(localized("回收区"), value: localized("%@ 张", preview.trashCount.formatted())) }
                    if preview.assetCount > 0 { LabeledContent(localized("本地图像"), value: localized("%@ 张", preview.assetCount.formatted())) }
                    if preview.missingImages > 0 { LabeledContent(localized("待定位的图片"), value: localized("%@ 张", preview.missingImages.formatted())) }
                    if preview.skippedNotes > 0 { LabeledContent(localized("无法读取的便签"), value: localized("%@ 张", preview.skippedNotes.formatted())) }
                    if preview.skippedFiles > 0 { LabeledContent(localized("跳过的文件或引用"), value: localized("%@ 项", preview.skippedFiles.formatted())) }
                    if preview.recoveryCount > 0 { LabeledContent(localized("恢复文件"), value: localized("%@ 项", preview.recoveryCount.formatted())) }
                    if preview.hasLegacyWorkspaceIdentity {
                        Button(localized("选择旧版恢复目录…")) {
                            if let directory = MigrationSourcePicker.directory(prompt: localized("核对旧恢复稿")) {
                                migration.inspectRecovery(directory)
                            }
                        }.disabled(migration.working)
                    }
                    if let recovery = migration.recovery {
                        LabeledContent(localized("匹配的旧恢复稿"), value: localized("%@ 份", recovery.differentDrafts.formatted()))
                        if recovery.identicalDrafts > 0 {
                            LabeledContent(localized("与正文相同"), value: localized("%@ 份", recovery.identicalDrafts.formatted()))
                        }
                        if recovery.skippedFiles > 0 {
                            LabeledContent(localized("无法配对的恢复稿"), value: localized("%@ 份", recovery.skippedFiles.formatted()))
                        }
                    }
                    if preview.hasDuplicate {
                        Text(localized("本机已有同一工作区。"))
                        Button(localized("使用现有工作区")) { migration.apply(.keepExisting) }.disabled(migration.working)
                        Button(localized("导入为副本…")) { confirm(.copy) }.disabled(migration.working)
                        Button(localized("预览合并")) { migration.previewMerge() }.disabled(migration.working)
                    } else {
                        Button(localized("导入工作区…")) { confirm(.importWorkspace) }.disabled(migration.working)
                    }
                    Button(localized("取消预览"), action: migration.cancelPreview).disabled(migration.working)
                }
            }
            if let merge = migration.merge {
                Section(localized("合并预览")) {
                    LabeledContent(localized("合并后便签"), value: localized("%@ 张", merge.noteCount.formatted()))
                    LabeledContent(localized("新增"), value: localized("%@ 组 · %@ 张便签 · %@ 张图片", merge.addedGroups.formatted(), merge.addedNotes.formatted(), merge.addedImages.formatted()))
                    if merge.duplicateNotes > 0 {
                        LabeledContent(localized("保留本机的同一便签"), value: localized("%@ 张", merge.duplicateNotes.formatted()))
                    }
                    Button(localized("合并到新工作区…"), action: confirmMerge).disabled(migration.working)
                }
            }
            if let result = migration.receipt {
                Section(result.reusedExisting ? localized("现有工作区") : localized("已导入")) {
                    Text(result.name)
                    Button(localized("在便签中打开"), action: migration.openWorkspace)
                }
            }
            if let recent = migration.recentCopy {
                Section(localized("最近导入的工作区")) {
                    LabeledContent(recent.name) { Text(recent.date, format: .dateTime.year().month().day()) }
                    Button(localized("撤销这次导入…")) { confirmUndo(recent) }.disabled(migration.working)
                }
            }
            if let reverted = migration.revertedCopy {
                Section(localized("撤销的工作区")) {
                    Button(localized("在访达中查看")) { NSWorkspace.shared.activateFileViewerSelecting([reverted]) }
                }
            }
        }
        .formStyle(.grouped)
        .task { await migration.refreshRecentCopy() }
    }

    private func confirm(_ destination: NotesWorkspaceImportStore.Destination) {
        let alert = NSAlert()
        alert.messageText = localized("导入这个便签工作区？")
        alert.informativeText = localized("工作区将复制到本机。完成后可在便签中打开。")
        alert.addButton(withTitle: localized("导入"))
        alert.addButton(withTitle: localized("取消"))
        if alert.runModal() == .alertFirstButtonReturn { migration.apply(destination) }
    }

    private func confirmMerge() {
        let alert = NSAlert()
        alert.messageText = localized("将这些便签合并到新工作区？")
        alert.informativeText = localized("合并副本保存当前工作区的便签，并补入备份中新增的项目。")
        alert.addButton(withTitle: localized("创建合并副本"))
        alert.addButton(withTitle: localized("取消"))
        if alert.runModal() == .alertFirstButtonReturn { migration.applyMerge() }
    }

    private func confirmUndo(_ copy: NotesWorkspaceImportStore.RecentCopy) {
        let alert = NSAlert()
        alert.messageText = localized("撤销「%@」的导入？", copy.name)
        alert.informativeText = localized("应用会把这个工作区及其内容移到本机恢复区。")
        alert.addButton(withTitle: localized("撤销导入"))
        alert.addButton(withTitle: localized("取消"))
        if alert.runModal() == .alertFirstButtonReturn { migration.undo(copy.id) }
    }
}
#endif

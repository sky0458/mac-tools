#if os(macOS)
import AppKit
import MacToolsCore
import SwiftUI
import UniformTypeIdentifiers

struct RolanPreferencesMigrationSections: View {
    @ObservedObject var migration: RolanPreferencesMigrationHandler

    var body: some View {
        Section("启动器设置") {
            Button("选择设置 JSON…") {
                if let url = MigrationSourcePicker.choose(types: [.json], directories: false, prompt: "预览启动器设置") {
                    migration.inspect(url)
                }
            }
            .disabled(migration.working)
            if migration.working { ProgressView().controlSize(.small) }
            if let feedback = migration.feedback { Text(feedback).foregroundStyle(.secondary) }
            if let preferences = migration.source {
                if let value = preferences.hideOnClickOutside {
                    LabeledContent("失焦时收起", value: value ? "开启" : "关闭")
                }
                if let value = preferences.hideAfterLaunch {
                    LabeledContent("打开后收起", value: value ? "开启" : "关闭")
                }
                if let value = preferences.searchApplicationsFolder {
                    LabeledContent("搜索本机应用", value: value ? "开启" : "关闭")
                }
                if migration.panelProposal?.hasChanges == true {
                    Button("导入面板设置…") {
                        confirm("导入 Rolan 面板设置？", details: "应用会创建导入前的启动器快照。",
                                action: migration.applyPanel)
                    }
                    .disabled(migration.working)
                }
                if let preference = preferences.shortcut {
                    switch preference {
                    case .assigned(let key): LabeledContent("旧呼出键", value: key.displayDescription)
                    case .disabled: LabeledContent("旧呼出键", value: "关闭")
                    }
                }
                if let proposal = migration.shortcutProposal {
                    if proposal.hasChanges, !proposal.alreadyApplied {
                        Button("导入呼出键…") {
                            let before = proposal.before.effectiveShortcut?.displayDescription ?? "关闭"
                            let after = proposal.after.effectiveShortcut?.displayDescription ?? "关闭"
                            confirm("导入 Rolan 呼出键？", details: "\(before) → \(after)", action: migration.applyShortcut)
                        }
                        .disabled(migration.working)
                    }
                }
            }
            if let last = migration.lastShortcutImport {
                Button("撤销最近的呼出键导入…") {
                    confirm("撤销呼出键导入？", details: "将恢复这次导入之前保存的呼出键。") {
                        migration.undoShortcut(last.batchID)
                    }
                }
                .disabled(migration.working)
            }
        }
        .task { await migration.refreshShortcutHistory() }
    }

    private func confirm(_ title: String, details: String, action: () -> Void) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = details
        alert.addButton(withTitle: "确认")
        alert.addButton(withTitle: "取消")
        if alert.runModal() == .alertFirstButtonReturn { action() }
    }
}
#endif

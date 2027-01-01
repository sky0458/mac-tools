#if os(macOS)
import AppKit
import MacToolsCore
import SwiftUI
import UniformTypeIdentifiers

struct RolanPreferencesMigrationSections: View {
    @ObservedObject var migration: RolanPreferencesMigrationHandler

    var body: some View {
        Section(localized("启动器设置")) {
            Button(localized("选择设置 JSON…")) {
                if let url = MigrationSourcePicker.choose(types: [.json], directories: false, prompt: localized("预览启动器设置")) {
                    migration.inspect(url)
                }
            }
            .disabled(migration.working)
            if migration.working { ProgressView().controlSize(.small) }
            if let feedback = migration.feedback { Text(feedback).foregroundStyle(.secondary) }
            if let preferences = migration.source {
                if let value = preferences.hideOnClickOutside {
                    LabeledContent(localized("失焦时收起"), value: value ? localized("开启") : localized("关闭"))
                }
                if let value = preferences.hideAfterLaunch {
                    LabeledContent(localized("打开后收起"), value: value ? localized("开启") : localized("关闭"))
                }
                if let value = preferences.searchApplicationsFolder {
                    LabeledContent(localized("搜索本机应用"), value: value ? localized("开启") : localized("关闭"))
                }
                if migration.panelProposal?.hasChanges == true {
                    Button(localized("导入面板设置…")) {
                        confirm(localized("导入 Rolan 面板设置？"), details: localized("应用会创建导入前的启动器快照。"),
                                action: migration.applyPanel)
                    }
                    .disabled(migration.working)
                }
                if let preference = preferences.shortcut {
                    switch preference {
                    case .assigned(let key): LabeledContent(localized("旧呼出键"), value: key.displayDescription)
                    case .disabled: LabeledContent(localized("旧呼出键"), value: localized("关闭"))
                    }
                }
                if let proposal = migration.shortcutProposal {
                    if proposal.hasChanges, !proposal.alreadyApplied {
                        Button(localized("导入呼出键…")) {
                            let before = proposal.before.effectiveShortcut?.displayDescription ?? localized("关闭")
                            let after = proposal.after.effectiveShortcut?.displayDescription ?? localized("关闭")
                            confirm(localized("导入 Rolan 呼出键？"), details: "\(before) → \(after)", action: migration.applyShortcut)
                        }
                        .disabled(migration.working)
                    }
                }
            }
            if let last = migration.lastShortcutImport {
                Button(localized("撤销最近的呼出键导入…")) {
                    confirm(localized("撤销呼出键导入？"), details: localized("将恢复这次导入之前保存的呼出键。")) {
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
        alert.addButton(withTitle: localized("确认"))
        alert.addButton(withTitle: localized("取消"))
        if alert.runModal() == .alertFirstButtonReturn { action() }
    }
}
#endif

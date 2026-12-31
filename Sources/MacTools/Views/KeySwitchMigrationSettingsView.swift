#if os(macOS)
import AppKit
import MacToolsCore
import SwiftUI
import UniformTypeIdentifiers

struct KeySwitchMigrationSettingsView: View {
    @ObservedObject var migration: KeySwitchMigrationHandler

    var body: some View {
        Form {
            Section("KeySwitch") {
                Button("选择偏好、配置或备份目录…") {
                    if let url = MigrationSourcePicker.choose(types: [.propertyList, .json], directories: true, prompt: "预览键盘设置") {
                        migration.inspect(url)
                    }
                }
                .disabled(migration.working)
                if migration.working { ProgressView().controlSize(.small) }
                if let feedback = migration.feedback { Text(feedback).foregroundStyle(.secondary) }
            }
            if let preview = migration.preview {
                Section("导入预览") {
                    LabeledContent("配置版本", value: preview.version == .physicalV1 ? "本地 0.1" : "本地 0.2")
                    if let sides = preview.sides {
                        LabeledContent("左侧 Win 与 Alt", value: sides.left ? "交换" : "保持原样")
                        LabeledContent("右侧 Win 与 Alt", value: sides.right ? "交换" : "保持原样")
                    }
                    if let toggle = preview.toggle { LabeledContent("切换模式", value: describe(toggle)) }
                    if let restore = preview.restore { LabeledContent("恢复默认", value: describe(restore)) }
                    if preview.legacyDeviceCount > 0 {
                        LabeledContent("需要重新选择的设备", value: "\(preview.legacyDeviceCount) 项")
                    }
                    if preview.hasLegacyRecovery {
                        Text("备份包含旧恢复记录。请先恢复旧版并核对键位。").foregroundStyle(.secondary)
                    }
                    ForEach(preview.issues, id: \.rawValue) { Text(label($0)).foregroundStyle(.secondary) }
                    if let proposal = migration.proposal {
                        if proposal.alreadyApplied {
                            Text("这份配置已导入。")
                        } else if proposal.hasChanges {
                            Button("导入键盘设置…", action: confirmImport).disabled(migration.working)
                        } else {
                            Text("当前设置与这份配置一致。")
                        }
                    }
                }
                if !preview.profiles.isEmpty {
                    Section("备份中的方案") {
                        ForEach(preview.profiles) { profile in
                            LabeledContent(profile.name, value: profile.supportedSides == nil ? "高级方案" : "左右 Win／Alt")
                        }
                    }
                }
            }
            if let last = migration.lastImport {
                Section("最近的键盘设置导入") {
                    Text(last.date, format: .dateTime.year().month().day().hour().minute()).foregroundStyle(.secondary)
                    Button("撤销这次导入…") { confirmUndo(last.batchID) }.disabled(migration.working)
                }
            }
        }
        .formStyle(.grouped)
        .task { await migration.refreshHistory() }
    }

    private func describe(_ shortcut: ShortcutPreference) -> String {
        switch shortcut {
        case .assigned(let value): value.description
        case .disabled: "关闭"
        }
    }

    private func label(_ issue: KeySwitchMigrationPreview.Issue) -> String {
        switch issue {
        case .unsupportedShortcut: "部分快捷键需要重新录制。"
        case .duplicateShortcuts: "备份中有重复快捷键，需重新分配。"
        case .advancedProfiles: "高级方案随本次导入归档，等待后续版本设置。"
        }
    }

    private func confirmImport() {
        let alert = NSAlert()
        alert.messageText = "导入这些键盘设置？"
        alert.informativeText = "下一次改键前，请在「键盘」手动选择外接设备。"
        alert.addButton(withTitle: "导入")
        alert.addButton(withTitle: "取消")
        if alert.runModal() == .alertFirstButtonReturn { migration.apply() }
    }

    private func confirmUndo(_ batch: String) {
        let alert = NSAlert()
        alert.messageText = "撤销这次键盘设置导入？"
        alert.informativeText = "应用会读取并恢复导入前的键盘设置及快捷键。"
        alert.addButton(withTitle: "撤销导入")
        alert.addButton(withTitle: "取消")
        if alert.runModal() == .alertFirstButtonReturn { migration.undo(batch) }
    }
}
#endif

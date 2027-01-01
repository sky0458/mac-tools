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
                Button(localized("选择本地偏好、配置或备份目录…")) {
                    if let url = MigrationSourcePicker.choose(types: [.propertyList, .json], directories: true, prompt: localized("预览键盘设置")) {
                        migration.inspect(url)
                    }
                }
                .disabled(migration.working)
                Button(localized("选择远程偏好…")) {
                    if let url = MigrationSourcePicker.preferences() { migration.inspect(url, remote: true) }
                }
                .disabled(migration.working)
                if migration.working { ProgressView().controlSize(.small) }
                if let feedback = migration.feedback { Text(feedback).foregroundStyle(.secondary) }
            }
            if let preview = migration.preview {
                Section(localized("导入预览")) {
                    LabeledContent(localized("配置版本"), value: versionLabel(preview.version))
                    if let sides = preview.sides {
                        LabeledContent(localized("左侧 Win 与 Alt"), value: sides.left ? localized("交换") : localized("保持原样"))
                        LabeledContent(localized("右侧 Win 与 Alt"), value: sides.right ? localized("交换") : localized("保持原样"))
                    }
                    if let toggle = preview.toggle { LabeledContent(localized("切换模式"), value: describe(toggle)) }
                    if let restore = preview.restore { LabeledContent(localized("恢复默认"), value: describe(restore)) }
                    if let remote = preview.remote {
                        LabeledContent(localized("会话映射"), value: remote.supportsMapping ? localized("Option 与 Command 互换") : localized("待核对旧方案"))
                        if let position = remote.position { LabeledContent(localized("旧事件位置"), value: positionLabel(position)) }
                        if let replay = remote.replay { LabeledContent(localized("旧持续修饰键兼容"), value: replay ? localized("开启") : localized("关闭")) }
                    }
                    if preview.legacyDeviceCount > 0 {
                        LabeledContent(localized("需要重新选择的设备"), value: localized("%@ 项", preview.legacyDeviceCount.formatted()))
                    }
                    if preview.hasLegacyRecovery {
                        Text(localized("备份包含旧恢复记录。请先恢复旧版并核对键位。")).foregroundStyle(.secondary)
                    }
                    ForEach(preview.issues, id: \.rawValue) { Text(label($0)).foregroundStyle(.secondary) }
                    if let proposal = migration.proposal {
                        if proposal.alreadyApplied {
                            Text(localized("这份配置已导入。"))
                        } else if proposal.hasChanges {
                            Button(localized("导入键盘设置…"), action: confirmImport).disabled(migration.working)
                        } else {
                            Text(localized("当前设置与这份配置一致。"))
                        }
                    }
                }
                if !preview.profiles.isEmpty {
                    Section(localized("备份中的方案")) {
                        ForEach(preview.profiles) { profile in
                            LabeledContent(profile.name, value: profile.supportedSides == nil ? localized("高级方案") : localized("左右 Win／Alt"))
                        }
                    }
                }
            }
            if let last = migration.lastImport {
                Section(localized("最近的键盘设置导入")) {
                    Text(last.date, format: .dateTime.year().month().day().hour().minute()).foregroundStyle(.secondary)
                    Button(localized("撤销这次导入…")) { confirmUndo(last.batchID) }.disabled(migration.working)
                }
            }
        }
        .formStyle(.grouped)
        .task { await migration.refreshHistory() }
    }

    private func describe(_ shortcut: ShortcutPreference) -> String {
        switch shortcut {
        case .assigned(let value): value.displayDescription
        case .disabled: localized("关闭")
        }
    }

    private func label(_ issue: KeySwitchMigrationPreview.Issue) -> String {
        switch issue {
        case .unsupportedShortcut: localized("部分快捷键需要重新录制。")
        case .duplicateShortcuts: localized("备份中有重复快捷键，需重新分配。")
        case .advancedProfiles: localized("高级方案随本次导入归档，等待后续版本设置。")
        case .remoteMapping: localized("旧会话排列需要手动核对。")
        case .remotePosition: localized("本版会话转换使用会话入口末端。")
        case .remoteReplay: localized("本版使用内置的持续修饰键兼容设置。")
        }
    }

    private func versionLabel(_ version: KeySwitchMigrationPreview.Version) -> String {
        switch version {
        case .physicalV1: localized("本地 0.1")
        case .physicalV2: localized("本地 0.2")
        case .remoteV2: localized("远程 0.2.3")
        }
    }

    private func positionLabel(_ position: KeySwitchMigrationPreview.RemoteOptions.Position) -> String {
        switch position {
        case .annotatedTail: localized("应用投递层")
        case .sessionTail: localized("会话入口末端")
        case .sessionHead: localized("会话入口前端")
        }
    }

    private func confirmImport() {
        let alert = NSAlert()
        alert.messageText = localized("导入这些键盘设置？")
        alert.informativeText = migration.preview?.remote == nil
            ? localized("下一次改键前，请在「键盘」手动选择外接设备。")
            : localized("导入后会话保留默认输入状态，可在「键盘」核对后手动启用。")
        alert.addButton(withTitle: localized("导入"))
        alert.addButton(withTitle: localized("取消"))
        if alert.runModal() == .alertFirstButtonReturn { migration.apply() }
    }

    private func confirmUndo(_ batch: String) {
        let alert = NSAlert()
        alert.messageText = localized("撤销这次键盘设置导入？")
        alert.informativeText = localized("应用会读取并恢复导入前的键盘设置及快捷键。")
        alert.addButton(withTitle: localized("撤销导入"))
        alert.addButton(withTitle: localized("取消"))
        if alert.runModal() == .alertFirstButtonReturn { migration.undo(batch) }
    }
}
#endif

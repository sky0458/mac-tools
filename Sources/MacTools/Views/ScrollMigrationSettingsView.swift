#if os(macOS)
import AppKit
import MacToolsCore
import SwiftUI

struct ScrollMigrationSettingsView: View {
    @ObservedObject var migration: ScrollMigrationHandler

    var body: some View {
        Form {
            Section("Scroll Reverser") {
                Button(localized("选择偏好副本…")) {
                    if let url = MigrationSourcePicker.preferences() { migration.inspect(url) }
                }
                .disabled(migration.working)
                if migration.working { ProgressView().controlSize(.small) }
                if let feedback = migration.feedback { Text(feedback).foregroundStyle(.secondary) }
            }
            if let preview = migration.preview {
                Section(localized("导入预览")) {
                    if let rules = preview.legacy {
                        LabeledContent(localized("偏好版本"), value: "1.x")
                        LabeledContent(localized("鼠标纵向"), value: direction(rules.mouseVertical))
                        LabeledContent(localized("鼠标横向"), value: direction(rules.mouseHorizontal))
                        LabeledContent(localized("触控板纵向"), value: direction(rules.trackpadVertical))
                        LabeledContent(localized("触控板横向"), value: direction(rules.trackpadHorizontal))
                        LabeledContent(localized("纵向滚轮步长"), value: rules.step.enabled ? localized("%@ 行", rules.step.lines.formatted()) : localized("保持系统步长"))
                    }
                    if let sources = preview.sources {
                        LabeledContent(localized("偏好版本"), value: "2.x")
                        LabeledContent(localized("来源记录"), value: localized("%@ 条", sources.rowCount.formatted()))
                        LabeledContent(localized("已识别设备"), value: localized("%@ 项", sources.deviceCount.formatted()))
                        LabeledContent(localized("已识别应用"), value: localized("%@ 项", sources.applicationCount.formatted()))
                        if let proposal = migration.proposal, !proposal.alreadyApplied {
                            let installable = sources.installableCount(in: proposal.before.value ?? VerticalScrollSettings())
                            LabeledContent(localized("可导入来源"), value: localized("%@ 项", installable.formatted()))
                            if installable < sources.deviceCount + sources.applicationCount {
                                Text(localized("部分来源超过设置容量。已有规则会保留。")).foregroundStyle(.secondary)
                            }
                        }
                    }
                    if let wasEnabled = preview.previouslyEnabled {
                        LabeledContent(localized("来源开关"), value: wasEnabled ? localized("开启") : localized("关闭"))
                    }
                    ForEach(preview.issues, id: \.rawValue) { Text(label($0)).foregroundStyle(.secondary) }
                    if let proposal = migration.proposal {
                        if proposal.alreadyApplied {
                            Text(localized("这份偏好已导入。"))
                        } else if proposal.hasChanges {
                            Button(localized("导入滚动设置…"), action: confirmImport).disabled(migration.working)
                        } else if preview.legacy != nil {
                            Text(localized("当前设置与这份偏好一致。"))
                        } else {
                            Text(localized("没有需要应用的规则。"))
                        }
                    }
                }
            }
            if let last = migration.lastImport {
                Section(localized("最近的滚动设置导入")) {
                    Text(last.date, format: .dateTime.year().month().day().hour().minute())
                        .foregroundStyle(.secondary)
                    Button(localized("撤销这次导入…")) { confirmUndo(last.batchID) }.disabled(migration.working)
                }
            }
        }
        .formStyle(.grouped)
        .task { await migration.refreshHistory() }
    }

    private func direction(_ value: ScrollDirection) -> String {
        value == .reversed ? localized("相对系统反转") : localized("保持系统方向")
    }

    private func label(_ issue: ScrollMigrationPreview.Issue) -> String {
        switch issue {
        case .unsupportedValues: localized("部分配置无法识别，请核对预览。")
        case .adjustedStep: localized("滚轮步长已调整至支持的范围。")
        case .unidentifiedSource: localized("部分设备或应用无法匹配本机可识别的来源。")
        case .duplicatedSource: localized("有来源对应同一项规则，待手动确认。")
        case .limitedSources: localized("已检查前 256 条来源记录。")
        }
    }

    private func confirmImport() {
        let alert = NSAlert()
        alert.messageText = localized("导入这些滚动规则？")
        alert.informativeText = localized("导入会关闭当前滚动修改。导入完成后，可在「滚动」检查来源、启用并试滚。")
        alert.addButton(withTitle: localized("导入"))
        alert.addButton(withTitle: localized("取消"))
        if alert.runModal() == .alertFirstButtonReturn { migration.apply() }
    }

    private func confirmUndo(_ batch: String) {
        let alert = NSAlert()
        alert.messageText = localized("撤销这次滚动设置导入？")
        alert.informativeText = localized("将恢复旧规则和导入前的启用状态。")
        alert.addButton(withTitle: localized("撤销导入"))
        alert.addButton(withTitle: localized("取消"))
        if alert.runModal() == .alertFirstButtonReturn { migration.undo(batch) }
    }
}
#endif

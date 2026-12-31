#if os(macOS)
import AppKit
import MacToolsCore
import SwiftUI

struct ScrollMigrationSettingsView: View {
    @ObservedObject var migration: ScrollMigrationHandler

    var body: some View {
        Form {
            Section("Scroll Reverser") {
                Button("选择偏好副本…") {
                    if let url = MigrationSourcePicker.preferences() { migration.inspect(url) }
                }
                .disabled(migration.working)
                if migration.working { ProgressView().controlSize(.small) }
                if let feedback = migration.feedback { Text(feedback).foregroundStyle(.secondary) }
            }
            if let preview = migration.preview {
                Section("导入预览") {
                    let rules = preview.legacy
                    LabeledContent("偏好版本", value: "1.x")
                    LabeledContent("鼠标纵向", value: direction(rules.mouseVertical))
                    LabeledContent("鼠标横向", value: direction(rules.mouseHorizontal))
                    LabeledContent("触控板纵向", value: direction(rules.trackpadVertical))
                    LabeledContent("触控板横向", value: direction(rules.trackpadHorizontal))
                    LabeledContent("纵向滚轮步长", value: rules.step.enabled ? "\(rules.step.lines) 行" : "保持系统步长")
                    if let wasEnabled = preview.previouslyEnabled {
                        LabeledContent("来源开关", value: wasEnabled ? "开启" : "关闭")
                    }
                    ForEach(preview.issues, id: \.rawValue) { Text(label($0)).foregroundStyle(.secondary) }
                    if let proposal = migration.proposal {
                        if proposal.alreadyApplied {
                            Text("这份偏好已导入。")
                        } else if proposal.hasChanges {
                            Button("导入滚动设置…", action: confirmImport).disabled(migration.working)
                        } else {
                            Text("当前设置与这份偏好一致。")
                        }
                    }
                }
            }
            if let last = migration.lastImport {
                Section("最近的滚动设置导入") {
                    Text(last.date, format: .dateTime.year().month().day().hour().minute())
                        .foregroundStyle(.secondary)
                    Button("撤销这次导入…") { confirmUndo(last.batchID) }.disabled(migration.working)
                }
            }
        }
        .formStyle(.grouped)
        .task { await migration.refreshHistory() }
    }

    private func direction(_ value: ScrollDirection) -> String {
        value == .reversed ? "相对系统反转" : "保持系统方向"
    }

    private func label(_ issue: ScrollMigrationPreview.Issue) -> String {
        switch issue {
        case .unsupportedValues: "有无法识别的值，预览显示旧版默认设置。"
        case .adjustedStep: "滚轮步长已调整至支持的范围。"
        }
    }

    private func confirmImport() {
        let alert = NSAlert()
        alert.messageText = "导入这些滚动规则？"
        alert.informativeText = "导入会关闭当前滚动修改。导入完成后，可在「滚动」启用并试滚。"
        alert.addButton(withTitle: "导入")
        alert.addButton(withTitle: "取消")
        if alert.runModal() == .alertFirstButtonReturn { migration.apply() }
    }

    private func confirmUndo(_ batch: String) {
        let alert = NSAlert()
        alert.messageText = "撤销这次滚动设置导入？"
        alert.informativeText = "将恢复旧规则和导入前的启用状态。"
        alert.addButton(withTitle: "撤销导入")
        alert.addButton(withTitle: "取消")
        if alert.runModal() == .alertFirstButtonReturn { migration.undo(batch) }
    }
}
#endif

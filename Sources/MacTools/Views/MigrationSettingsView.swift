#if os(macOS)
import AppKit
import MacToolsCore
import SwiftUI
import UniformTypeIdentifiers

struct MigrationSettingsView: View {
    @ObservedObject var migration: MigrationHandler

    var body: some View {
        Form {
            Section("Ice") {
                Button("选择 Ice 偏好副本…", action: chooseIce)
                    .disabled(migration.working)
                if migration.working {
                    ProgressView("正在读取偏好…").controlSize(.small)
                }
                if let problem = migration.problem {
                    Text(problem).foregroundStyle(.secondary)
                }
            }
            if let preview = migration.icePreview {
                settings(in: preview)
                if !preview.deferred.isEmpty || !preview.issues.isEmpty {
                    Section("待核对") {
                        ForEach(preview.deferred, id: \.rawValue) { Text(label($0)) }
                        ForEach(preview.issues, id: \.rawValue) { Text(label($0)) }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func settings(in preview: IceMigrationPreview) -> some View {
        Section("导入预览") {
            if let enabled = preview.autoCollapse { LabeledContent("自动收起", value: enabled ? "开启" : "关闭") }
            if let delay = preview.delay { LabeledContent("自动收起延时", value: "\(delay) 秒") }
            ForEach(IceMigrationPreview.Action.allCases, id: \.self) { action in
                if let shortcut = preview.shortcuts[action] {
                    LabeledContent(label(action), value: description(shortcut))
                }
            }
            if preview.legacySectionCount > 0 { LabeledContent("旧分区记录", value: "\(preview.legacySectionCount) 条") }
            if preview.controlPositionCount > 0 { LabeledContent("控制项位置", value: "\(preview.controlPositionCount) 条") }
        }
    }

    private func chooseIce() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowedContentTypes = [.propertyList]
        panel.allowsMultipleSelection = false
        panel.prompt = "预览偏好"
        if panel.runModal() == .OK, let url = panel.url { migration.inspectIce(url) }
    }

    private func label(_ action: IceMigrationPreview.Action) -> String {
        switch action {
        case .hidden: "展开隐藏项目"
        case .alwaysHidden: "显示始终隐藏项目"
        case .search: "搜索菜单栏项目"
        }
    }

    private func description(_ preference: ShortcutPreference) -> String {
        switch preference {
        case .assigned(let shortcut): shortcut.description
        case .disabled: "关闭"
        }
    }

    private func label(_ feature: IceMigrationPreview.Deferred) -> String {
        switch feature {
        case .bar: "独立图标条可在后续版本设置。"
        case .click: "空白点击触发可在后续版本设置。"
        case .hover: "悬停触发可在后续版本设置。"
        case .scroll: "滚动触发可在后续版本设置。"
        case .advancedCollapse: "旧收起策略需要人工核对。"
        case .appearance: "旧外观设置随对应功能迁移。"
        case .additionalShortcuts: "其他快捷键需要逐项确认。"
        case .layout: "分区和位置以本机菜单栏识别结果为准。"
        }
    }

    private func label(_ issue: IceMigrationPreview.Issue) -> String {
        switch issue {
        case .unsupportedValues: "有格式不受支持的值。"
        case .adjustedInterval: "收起延时已调整到 2–30 秒范围。"
        case .damagedSections: "旧分区记录无法解析。"
        case .duplicateShortcuts: "来源中有快捷键重复，需手动分配。"
        case .ambiguousControlNames: "有同名控制项，需在菜单栏确认。"
        }
    }
}
#endif

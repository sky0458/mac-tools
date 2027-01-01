#if os(macOS)
import AppKit
import MacToolsCore
import SwiftUI
import UniformTypeIdentifiers

struct MigrationSettingsView: View {
    private enum Source: Hashable { case ice, scroll, keyboard, launcher, notes }
    let migration: MigrationHandler
    let scroll: ScrollMigrationHandler
    let keySwitch: KeySwitchMigrationHandler
    let rolan: RolanMigrationHandler
    let notes: NotesWorkspaceImportHandler
    @State private var source: Source = .ice

    var body: some View {
        VStack(spacing: 0) {
            Picker("迁移来源", selection: $source) {
                Text("Ice").tag(Source.ice)
                Text("Scroll Reverser").tag(Source.scroll)
                Text("KeySwitch").tag(Source.keyboard)
                Text("Rolan").tag(Source.launcher)
                Text("PA 便签").tag(Source.notes)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .accessibilityLabel("迁移来源")
            .padding([.horizontal, .top], 14)
            switch source {
            case .ice: IceMigrationSettingsView(migration: migration)
            case .scroll: ScrollMigrationSettingsView(migration: scroll)
            case .keyboard: KeySwitchMigrationSettingsView(migration: keySwitch)
            case .launcher: RolanMigrationSettingsView(migration: rolan)
            case .notes: NotesWorkspaceImportSettingsView(migration: notes)
            }
        }
    }
}

private struct IceMigrationSettingsView: View {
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
                if let notice = migration.notice {
                    Text(notice).foregroundStyle(.secondary)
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
            if let last = migration.lastImport {
                Section("最近的 Ice 导入") {
                    Text(last.date, format: .dateTime.year().month().day().hour().minute())
                        .foregroundStyle(.secondary)
                    Button("撤销这次导入…") { confirmUndo(last.batchID) }
                        .disabled(migration.working)
                }
            }
        }
        .formStyle(.grouped)
        .task { await migration.refreshHistory() }
    }

    private func settings(in preview: IceMigrationPreview) -> some View {
        Section("导入预览") {
            if let enabled = preview.autoCollapse {
                let current = migration.proposal.map { $0.before.autoCollapse != false ? "开启" : "关闭" }
                LabeledContent("自动收起", value: transition(current, enabled ? "开启" : "关闭"))
            }
            if let delay = preview.delay {
                let current = migration.proposal.map { "\($0.before.delay ?? 5) 秒" }
                LabeledContent("自动收起延时", value: transition(current, "\(delay) 秒"))
            }
            ForEach(IceMigrationPreview.Action.allCases, id: \.self) { action in
                if let shortcut = preview.shortcuts[action] {
                    let current = migration.proposal.map { $0.before.shortcut(for: action)?.displayDescription ?? "未设置" }
                    LabeledContent(label(action), value: transition(current, description(shortcut)))
                }
            }
            if preview.legacySectionCount > 0 { LabeledContent("旧分区记录", value: "\(preview.legacySectionCount) 条") }
            if preview.controlPositionCount > 0 { LabeledContent("控制项位置", value: "\(preview.controlPositionCount) 条") }
            if let proposal = migration.proposal {
                if proposal.alreadyApplied {
                    Text("这份偏好已导入。").foregroundStyle(.secondary)
                } else if proposal.hasChanges {
                    Button("导入这些设置…", action: confirmImport).disabled(migration.working)
                }
            }
        }
    }

    private func transition(_ current: String?, _ next: String) -> String {
        guard let current, current != next else { return next }
        return "\(current) → \(next)"
    }

    private func confirmImport() {
        let alert = NSAlert()
        alert.messageText = "导入预览中的 Ice 设置？"
        alert.informativeText = "应用会保留导入前的菜单栏设置，供稍后撤销。"
        alert.addButton(withTitle: "导入")
        alert.addButton(withTitle: "取消")
        if alert.runModal() == .alertFirstButtonReturn { migration.applyIce() }
    }

    private func confirmUndo(_ batch: String) {
        let alert = NSAlert()
        alert.messageText = "撤销这次 Ice 导入？"
        alert.informativeText = "将恢复该次导入之前的菜单栏收起选项和快捷键。"
        alert.addButton(withTitle: "撤销导入")
        alert.addButton(withTitle: "取消")
        if alert.runModal() == .alertFirstButtonReturn { migration.undoIce(batch) }
    }

    private func chooseIce() {
        if let url = MigrationSourcePicker.preferences() { migration.inspectIce(url) }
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
        case .assigned(let shortcut): shortcut.displayDescription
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

@MainActor
enum MigrationSourcePicker {
    static func preferences() -> URL? {
        choose(types: [.propertyList], directories: false, prompt: "预览偏好")
    }

    static func choose(types: [UTType], directories: Bool, prompt: String) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = directories
        panel.canChooseFiles = true
        panel.allowedContentTypes = types
        panel.allowsMultipleSelection = false
        panel.prompt = prompt
        return panel.runModal() == .OK ? panel.url : nil
    }

    static func directory(prompt: String) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = prompt
        return panel.runModal() == .OK ? panel.url : nil
    }

    static func markdownFiles() -> [URL] {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        panel.prompt = "预览 Markdown"
        return panel.runModal() == .OK ? panel.urls : []
    }
}
#endif

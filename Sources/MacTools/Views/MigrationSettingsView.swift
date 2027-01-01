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
    let settingsRecovery: SettingsRecoveryHandler
    let showMenuBarInventory: () -> Void
    @State private var source: Source = .ice

    var body: some View {
        VStack(spacing: 0) {
            SettingsRecoveryBanner(recovery: settingsRecovery)
            Picker(localized("迁移来源"), selection: $source) {
                Text("Ice").tag(Source.ice)
                Text("Scroll Reverser").tag(Source.scroll)
                Text("KeySwitch").tag(Source.keyboard)
                Text("Rolan").tag(Source.launcher)
                Text(localized("PA 便签")).tag(Source.notes)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .accessibilityLabel(localized("迁移来源"))
            .padding([.horizontal, .top], 14)
            switch source {
            case .ice: IceMigrationSettingsView(migration: migration, showMenuBarInventory: showMenuBarInventory)
            case .scroll: ScrollMigrationSettingsView(migration: scroll)
            case .keyboard: KeySwitchMigrationSettingsView(migration: keySwitch)
            case .launcher: RolanMigrationSettingsView(migration: rolan)
            case .notes: NotesWorkspaceImportSettingsView(migration: notes)
            }
        }
        .onAppear { settingsRecovery.refresh() }
    }
}

private struct IceMigrationSettingsView: View {
    @ObservedObject var migration: MigrationHandler
    let showMenuBarInventory: () -> Void

    var body: some View {
        Form {
            Section("Ice") {
                Button(localized("选择 Ice 偏好副本…"), action: chooseIce)
                    .disabled(migration.working)
                if migration.working {
                    ProgressView(localized("正在读取偏好…")).controlSize(.small)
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
                if !preview.layoutHints.isEmpty { layoutReview }
                if !preview.deferred.isEmpty || !preview.issues.isEmpty {
                    Section(localized("待核对")) {
                        ForEach(preview.deferred, id: \.rawValue) { Text(label($0)) }
                        ForEach(preview.issues, id: \.rawValue) { Text(label($0)) }
                    }
                }
            }
            if let last = migration.lastImport {
                Section(localized("最近的 Ice 导入")) {
                    Text(last.date, format: .dateTime.year().month().day().hour().minute())
                        .foregroundStyle(.secondary)
                    Button(localized("撤销这次导入…")) { confirmUndo(last.batchID) }
                        .disabled(migration.working)
                }
            }
        }
        .formStyle(.grouped)
        .task { await migration.refreshHistory() }
    }

    private var layoutReview: some View {
        Section(localized("布局核对")) {
            Button(localized("核对本机菜单栏")) { migration.reviewLayout() }
                .disabled(migration.working || migration.reviewingLayout)
            if migration.reviewingLayout {
                ProgressView(localized("正在读取…")).controlSize(.small)
            }
            if let problem = migration.layoutProblem { Text(problem).foregroundStyle(.secondary) }
            ForEach(migration.layoutReview) { row in
                LabeledContent(row.hint.name, value: label(row.match))
            }
            Button(localized("打开菜单栏项目…"), action: showMenuBarInventory)
        }
    }

    private func label(_ match: IceLayoutReview.Match) -> String {
        switch match {
        case .iceControl(let section): localized("Ice 控制项 · %@", section.name)
        case .iceItem: localized("已匹配本机 Ice 项目")
        case .candidate(let application): localized("同名候选 · %@，待确认", application)
        case .systemItem: localized("系统锁定")
        case .ambiguous: localized("重名或分区冲突")
        case .missing: localized("当前未找到")
        }
    }

    private func settings(in preview: IceMigrationPreview) -> some View {
        Section(localized("导入预览")) {
            if let enabled = preview.autoCollapse {
                let current = migration.proposal.map { $0.before.autoCollapse != false ? localized("开启") : localized("关闭") }
                LabeledContent(localized("自动收起"), value: transition(current, enabled ? localized("开启") : localized("关闭")))
            }
            if let delay = preview.delay {
                let current = migration.proposal.map { localized("%@ 秒", ($0.before.delay ?? 5).formatted()) }
                LabeledContent(localized("自动收起延时"), value: transition(current, localized("%@ 秒", delay.formatted())))
            }
            ForEach(IceMigrationPreview.Action.allCases, id: \.self) { action in
                if let shortcut = preview.shortcuts[action] {
                    let current = migration.proposal.map { $0.before.shortcut(for: action)?.displayDescription ?? localized("未设置") }
                    LabeledContent(label(action), value: transition(current, description(shortcut)))
                }
            }
            if preview.legacySectionCount > 0 { LabeledContent(localized("旧分区记录"), value: localized("%@ 条", preview.legacySectionCount.formatted())) }
            if preview.controlPositionCount > 0 { LabeledContent(localized("控制项位置"), value: localized("%@ 条", preview.controlPositionCount.formatted())) }
            if let proposal = migration.proposal {
                if proposal.alreadyApplied {
                    Text(localized("这份偏好已导入。")).foregroundStyle(.secondary)
                } else if proposal.hasChanges {
                    Button(localized("导入这些设置…"), action: confirmImport).disabled(migration.working)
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
        alert.messageText = localized("导入预览中的 Ice 设置？")
        alert.informativeText = localized("应用会保留导入前的菜单栏设置，供稍后撤销。")
        alert.addButton(withTitle: localized("导入"))
        alert.addButton(withTitle: localized("取消"))
        if alert.runModal() == .alertFirstButtonReturn { migration.applyIce() }
    }

    private func confirmUndo(_ batch: String) {
        let alert = NSAlert()
        alert.messageText = localized("撤销这次 Ice 导入？")
        alert.informativeText = localized("将恢复该次导入之前的菜单栏收起选项和快捷键。")
        alert.addButton(withTitle: localized("撤销导入"))
        alert.addButton(withTitle: localized("取消"))
        if alert.runModal() == .alertFirstButtonReturn { migration.undoIce(batch) }
    }

    private func chooseIce() {
        if let url = MigrationSourcePicker.preferences() { migration.inspectIce(url) }
    }

    private func label(_ action: IceMigrationPreview.Action) -> String {
        switch action {
        case .hidden: localized("展开隐藏项目")
        case .alwaysHidden: localized("显示始终隐藏项目")
        case .search: localized("搜索菜单栏项目")
        }
    }

    private func description(_ preference: ShortcutPreference) -> String {
        switch preference {
        case .assigned(let shortcut): shortcut.displayDescription
        case .disabled: localized("关闭")
        }
    }

    private func label(_ feature: IceMigrationPreview.Deferred) -> String {
        switch feature {
        case .bar: localized("独立图标条可在后续版本设置。")
        case .click: localized("空白点击触发可在后续版本设置。")
        case .hover: localized("悬停触发可在后续版本设置。")
        case .scroll: localized("滚动触发可在后续版本设置。")
        case .advancedCollapse: localized("旧收起策略需要人工核对。")
        case .appearance: localized("旧外观设置随对应功能迁移。")
        case .additionalShortcuts: localized("其他快捷键需要逐项确认。")
        case .layout: localized("分区和位置以本机菜单栏识别结果为准。")
        }
    }

    private func label(_ issue: IceMigrationPreview.Issue) -> String {
        switch issue {
        case .unsupportedValues: localized("有格式不受支持的值。")
        case .adjustedInterval: localized("收起延时已调整到 2–30 秒范围。")
        case .damagedSections: localized("旧分区记录无法解析。")
        case .duplicateShortcuts: localized("来源中有快捷键重复，需手动分配。")
        case .ambiguousControlNames: localized("有同名控制项，需在菜单栏确认。")
        case .layoutLimit: localized("显示前 128 条布局线索。")
        }
    }
}

@MainActor
enum MigrationSourcePicker {
    static func preferences() -> URL? {
        choose(types: [.propertyList], directories: false, prompt: localized("预览偏好"))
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
        panel.prompt = localized("预览 Markdown")
        return panel.runModal() == .OK ? panel.urls : []
    }
}
#endif

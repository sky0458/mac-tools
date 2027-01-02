#if os(macOS)
import SwiftUI
import AppKit
import MacToolsCore

struct HostSettingsView: View {
    let version: String?
    let build: String?
    @ObservedObject var navigation: SettingsNavigation
    @ObservedObject var menuBar: MenuBarAccessHandler
    let showMenuBarInventory: () -> Void
    @ObservedObject var shortcut: SettingsShortcutHandler
    @ObservedObject var launcherShortcut: SettingsShortcutHandler
    @ObservedObject var notesShortcut: SettingsShortcutHandler
    let menuBarShortcuts: [SettingsShortcutHandler]
    let keyboardShortcuts: [SettingsShortcutHandler]
    @ObservedObject var loginItem: LoginItemHandler
    @ObservedObject var scroll: VerticalScrollHandler
    @ObservedObject var launcher: LauncherHandler
    let changeLauncherAvailability: (Bool) -> Void
    let itemShortcutRecorder: ShortcutRecorder
    @ObservedObject var notes: NotesHandler
    let changeNotesAvailability: (Bool) -> Void
    let showNotes: () -> Void
    @ObservedObject var keyboard: LocalKeyboardHandler
    @ObservedObject var remoteKeyboard: RemoteKeyboardHandler
    @ObservedObject var keyboardCommands: KeyboardCommandHandler
    @ObservedObject var migration: MigrationHandler
    @ObservedObject var scrollMigration: ScrollMigrationHandler
    @ObservedObject var keySwitchMigration: KeySwitchMigrationHandler
    @ObservedObject var rolanMigration: RolanMigrationHandler
    @ObservedObject var rolanPreferencesMigration: RolanPreferencesMigrationHandler
    @ObservedObject var notesMigration: NotesWorkspaceImportHandler
    let settingsRecovery: SettingsRecoveryHandler
    @State private var diagnosticReport: String?

    private let modulePages: [SettingsPage] = [.menuBar, .scroll, .keyboard, .launcher, .notes]

    var body: some View {
        NavigationSplitView {
            List(selection: $navigation.selection) {
                navigationRow(.general)
                Section(localized("模块")) { ForEach(modulePages) { navigationRow($0) } }
                Section(localized("应用")) {
                    ForEach([SettingsPage.shortcuts, .permissions, .migration, .about]) { navigationRow($0) }
                }
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 154, ideal: 188, max: 230)
            .accessibilityLabel(localized("设置导航"))
        } detail: {
            let page = navigation.selection ?? .general
            VStack(spacing: 0) {
                pageHeader(page)
                Divider()
                detail(for: page)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .navigationSplitViewStyle(.balanced)
        .onAppear { menuBar.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            menuBar.refresh()
            loginItem.refresh()
        }
    }

    private func navigationRow(_ page: SettingsPage) -> some View {
        Label(page.title, systemImage: page.symbol)
            .padding(.vertical, 2)
            .tag(page)
    }

    private func pageHeader(_ page: SettingsPage) -> some View {
        HStack(spacing: 13) {
            Image(systemName: page.symbol)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(Color.accentColor)
                .frame(width: 38, height: 38)
                .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                .accessibilityHidden(true)
            Text(page.title)
                .font(.title2.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 15)
    }

    @ViewBuilder
    private func detail(for page: SettingsPage) -> some View {
        switch page {
        case .general: general
        case .menuBar: menuBarSettings.disabled(migration.working)
        case .scroll: VerticalScrollSettingsView(scroll: scroll).disabled(scrollMigration.working)
        case .keyboard:
            LocalKeyboardSettingsView(keyboard: keyboard, remote: remoteKeyboard, commands: keyboardCommands)
                .disabled(keySwitchMigration.working)
        case .launcher:
            LauncherSettingsView(launcher: launcher, changeAvailability: changeLauncherAvailability,
                                 shortcutRecorder: itemShortcutRecorder)
        case .notes: notesSettings
        case .shortcuts:
            shortcutSettings.disabled(migration.working || keySwitchMigration.working || rolanPreferencesMigration.working)
        case .permissions: PermissionOverviewView()
        case .migration:
            MigrationSettingsView(migration: migration, scroll: scrollMigration, keySwitch: keySwitchMigration,
                                  rolan: rolanMigration, notes: notesMigration, settingsRecovery: settingsRecovery,
                                  showMenuBarInventory: showMenuBarInventory)
        case .about: about
        }
    }

    private var general: some View {
        Form {
            Section(localized("模块状态")) {
                ForEach(modulePages) { page in
                    Button { navigation.selection = page } label: {
                        HStack(spacing: 9) {
                            Label(page.title, systemImage: page.symbol)
                            Spacer(minLength: 4)
                            let status = moduleStatus(for: page)
                            Label(status.title, systemImage: status.symbol)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tertiary)
                                .accessibilityHidden(true)
                        }
                        .padding(.vertical, 2)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityValue(moduleStatus(for: page).title)
                }
            }
            Section {
                Picker(localized("托盘图标左键"), selection: Binding(
                    get: { menuBar.statusItemClickAction },
                    set: { menuBar.setStatusItemClickAction($0) }
                )) {
                    ForEach(StatusItemClickAction.allCases, id: \.self) { action in
                        Text(statusItemClickTitle(action)).tag(action)
                    }
                }
                if let problem = menuBar.problem {
                    Text(problem).font(.callout).foregroundStyle(.secondary)
                }
            }
            Section(localized("登录")) {
                Toggle(localized("登录时启动"), isOn: Binding(
                    get: { loginItem.isRegistered },
                    set: { loginItem.setRegistered($0) }
                ))
                .disabled(!loginItem.canChange)
                Text(loginItem.statusText).font(.callout).foregroundStyle(.secondary)
                if loginItem.needsApproval {
                    Button(localized("打开系统登录项设置…")) { loginItem.openSettings() }
                }
                if let problem = loginItem.problem {
                    Text(problem).font(.callout).foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
    }

    private func statusItemClickTitle(_ action: StatusItemClickAction) -> String {
        switch action {
        case .mainPanel: localized("主面板")
        case .launcher: localized("启动器")
        case .notes: localized("便签")
        case .menuBarItems: localized("菜单栏项目")
        case .toolboxMenu: localized("工具箱菜单")
        }
    }

    private func moduleStatus(for page: SettingsPage) -> ModuleStatus {
        switch page {
        case .menuBar: menuBar.status
        case .scroll: scroll.status
        case .keyboard: keyboardStatus
        case .launcher:
            ModuleStatus(enabled: launcher.enabled, authorized: true,
                         runtime: launcher.availabilityProblem == nil ? .idle : .needsAttention)
        case .notes:
            ModuleStatus(enabled: notes.enabled, authorized: true,
                         runtime: notes.availabilityProblem == nil ? .idle : .needsAttention)
        default: .ready
        }
    }

    private var keyboardStatus: ModuleStatus {
        switch keyboard.mappingState {
        case .active: return .running
        case .needsRecovery: return .needsAttention
        case .applying, .restoring: return .ready
        case .ready: break
        }
        switch remoteKeyboard.state {
        case .running: return .running
        case .needsAttention: return .needsAttention
        case .starting: return .ready
        case .off: return .off
        }
    }

    private var about: some View {
        Form {
            Section {
                LabeledContent(localized("桌面工具箱"), value: version ?? localized("开发构建"))
                if let build { LabeledContent(localized("构建号"), value: build) }
                LabeledContent(localized("许可证"), value: "GNU GPL v3")
                if let project = URL(string: "https://github.com/sky0458/mac-tools") {
                    Link(localized("查看项目与源码"), destination: project)
                }
            }
            UpdateCheckSection(version: version)
            Section(localized("诊断")) {
                Button(localized("生成诊断报告")) { diagnosticReport = makeDiagnosticReport() }
                if let diagnosticReport {
                    Text(diagnosticReport)
                        .font(.system(.callout, design: .monospaced))
                        .textSelection(.enabled)
                    Button(localized("拷贝报告")) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(diagnosticReport, forType: .string)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func makeDiagnosticReport() -> String {
        let usage = ProcessUsage.sample()
        let number = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(2))
        let memory = usage.footprintBytes.map { (Double($0) / 1_048_576).formatted(number) } ?? localized("不可用")
        let cpu = usage.cpuSeconds.map { $0.formatted(number) } ?? localized("不可用")
        let moduleStates = modulePages.map { "\($0.title) · \(moduleStatus(for: $0).title)" }
        return [
            "MacTools \(version ?? localized("开发构建"))", ProcessInfo.processInfo.operatingSystemVersionString,
            localized("物理内存占用 · %@ MiB", memory), localized("累计 CPU 时间 · %@ 秒", cpu),
        ].joined(separator: "\n") + "\n\n" + moduleStates.joined(separator: "\n")
    }

    private var shortcutSettings: some View {
        let bindings = [shortcut, launcherShortcut, notesShortcut] + menuBarShortcuts + keyboardShortcuts
        return Form {
            ForEach(bindings, id: \.action) { binding in
                ShortcutPreferenceSection(binding: binding) {
                    for other in bindings where other !== binding { other.cancelRecording() }
                }
            }
        }
        .formStyle(.grouped)
        .onAppear {
            for binding in bindings { binding.loadSavedWhileStopped() }
        }
        .onDisappear {
            for binding in bindings { binding.cancelRecording() }
        }
    }

    private var notesSettings: some View {
        Form {
            Section(localized("便签")) {
                Toggle(localized("启用便签"), isOn: Binding(get: { notes.enabled }, set: changeNotesAvailability))
                    .disabled(notes.changingAvailability)
                if notes.changingAvailability { ProgressView(localized("正在保存…")).controlSize(.small) }
                if let problem = notes.availabilityProblem { Text(problem).foregroundStyle(.secondary) }
                if notes.enabled { Button(localized("打开便签管理…"), action: showNotes).disabled(notes.changingAvailability) }
            }
            Section(localized("快捷键")) {
                LabeledContent(localized("当前生效"), value: notesShortcut.active?.displayDescription ?? localized("未设置"))
            }
        }
        .formStyle(.grouped)
    }

    private var menuBarSettings: some View {
        Form {
            Section(localized("菜单栏管理")) {
                Toggle(localized("启用菜单栏管理"), isOn: Binding(
                    get: { menuBar.settings.menuBarEnabled },
                    set: { menuBar.setEnabled($0) }
                ))
                LabeledContent(localized("辅助功能权限"), value: menuBar.authorized ? localized("已授权") : localized("未授权"))
                LabeledContent(localized("运行状态"), value: menuBar.status.title)
                Toggle(localized("自动收起"), isOn: Binding(
                    get: { menuBar.settings.menuBarAutoCollapse != false },
                    set: { menuBar.setAutoCollapse($0) }
                ))
                Stepper(value: Binding(
                    get: { menuBar.settings.menuBarCollapseDelay ?? 5 },
                    set: { menuBar.setCollapseDelay($0) }
                ), in: 2...30) {
                    LabeledContent(localized("自动收起延时"),
                                   value: localized("%@ 秒", (menuBar.settings.menuBarCollapseDelay ?? 5).formatted()))
                }
                .help(localized("鼠标停留在菜单栏或有菜单打开时暂停。结束操作后重新计时。"))
                .disabled(menuBar.settings.menuBarAutoCollapse == false)
                if menuBar.settings.menuBarEnabled {
                    Text(localized("从 MacTools 右键菜单选择「整理菜单栏…」。点击箭头展开普通隐藏区。按 ⌥ 点击展开全部，再按 ⌘ 拖动图标。"))
                        .foregroundStyle(.secondary)
                }
                Button(localized("打开系统权限设置…")) { menuBar.openPrivacySettings() }
                Button(localized("打开菜单栏项目…"), action: showMenuBarInventory)
                if let problem = menuBar.problem {
                    Text(problem).font(.callout).foregroundStyle(.secondary)
                }
            }
            if let keyboardSettings = URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension") {
                Section(localized("输入法菜单")) {
                    Link(localized("打开系统键盘设置…"), destination: keyboardSettings)
                    Text(localized("在「文本输入 → 编辑」中设置是否在菜单栏显示输入法菜单。"))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
    }

}

private extension ModuleStatus {
    var title: String {
        switch self {
        case .off: localized("关闭")
        case .waitingForPermission: localized("等待授权")
        case .ready: localized("就绪")
        case .running: localized("运行中")
        case .paused: localized("已暂停")
        case .needsAttention: localized("需处理")
        }
    }

    var symbol: String {
        switch self {
        case .off: "circle"
        case .waitingForPermission: "lock.circle"
        case .ready: "checkmark.circle"
        case .running: "checkmark.circle.fill"
        case .paused: "pause.circle"
        case .needsAttention: "exclamationmark.circle"
        }
    }
}

private struct ShortcutPreferenceSection: View {
    @ObservedObject var binding: SettingsShortcutHandler
    let cancelOther: () -> Void

    var body: some View {
        Section(binding.title) {
            LabeledContent(localized("当前生效"), value: binding.active?.displayDescription ?? localized("未设置"))
            if let saved = binding.saved, binding.active == nil {
                LabeledContent(localized("已选择"), value: saved.displayDescription)
            }
            if let candidate = binding.proposed {
                LabeledContent(localized("拟分配"), value: candidate.displayDescription)
            }
            if binding.recording {
                Button(localized("取消录制")) { binding.cancelRecording() }
                Text(localized("按下组合键，或按 Esc 取消。")).foregroundStyle(.secondary)
            } else {
                Button(localized("录制快捷键…")) {
                    cancelOther()
                    binding.beginRecording()
                }
            }
            if binding.proposed != nil {
                Button(localized("应用快捷键")) { binding.applyProposal() }
            }
            if binding.saved != nil {
                Button(localized("移除快捷键")) { binding.clear() }
            }
            if let message = binding.message {
                Text(message).font(.callout).foregroundStyle(.secondary)
            }
        }
    }
}
#endif

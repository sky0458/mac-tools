#if os(macOS)
import SwiftUI
import AppKit
import MacToolsCore

struct HostSettingsView: View {
    let version: String?
    @ObservedObject var menuBar: MenuBarAccessHandler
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

    var body: some View {
        TabView {
            general
                .tabItem { Label("通用", systemImage: "gearshape") }
            menuBarSettings
                .disabled(migration.working)
                .tabItem { Label("菜单栏", systemImage: "menubar.rectangle") }
            shortcutSettings
                .disabled(migration.working || keySwitchMigration.working || rolanPreferencesMigration.working)
                .tabItem { Label("快捷键", systemImage: "keyboard") }
            VerticalScrollSettingsView(scroll: scroll)
                .disabled(scrollMigration.working)
                .tabItem { Label("滚动", systemImage: "computermouse") }
            LocalKeyboardSettingsView(keyboard: keyboard, remote: remoteKeyboard, commands: keyboardCommands)
                .disabled(keySwitchMigration.working)
                .tabItem { Label("键盘", systemImage: "keyboard.badge.ellipsis") }
            LauncherSettingsView(launcher: launcher, changeAvailability: changeLauncherAvailability,
                                 shortcutRecorder: itemShortcutRecorder)
                .tabItem { Label("启动器", systemImage: "square.grid.2x2") }
            notesSettings
                .tabItem { Label("便签", systemImage: "note.text") }
            MigrationSettingsView(migration: migration, scroll: scrollMigration, keySwitch: keySwitchMigration,
                                  rolan: rolanMigration, notes: notesMigration)
                .tabItem { Label("数据与迁移", systemImage: "arrow.left.arrow.right") }
        }
        .frame(width: 496, height: 330)
        .onAppear { menuBar.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            menuBar.refresh()
            loginItem.refresh()
        }
    }

    private var general: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack(spacing: 16) {
                Image(systemName: "square.grid.2x2")
                    .font(.system(size: 25, weight: .medium))
                    .foregroundStyle(.primary)
                    .frame(width: 58, height: 58)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 16))
                    .accessibilityHidden(true)
                Text("桌面工具箱")
                    .font(.title2.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
            }

            VStack(spacing: 10) {
                LabeledContent("入口") { Text("菜单栏").foregroundStyle(.secondary) }
                if let version {
                    Divider()
                    LabeledContent("版本") { Text(version).monospacedDigit().foregroundStyle(.secondary) }
                }
            }
            .padding(16)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))

            VStack(alignment: .leading, spacing: 6) {
                Toggle("登录时启动", isOn: Binding(
                    get: { loginItem.isRegistered },
                    set: { loginItem.setRegistered($0) }
                ))
                .disabled(!loginItem.canChange)
                Text(loginItem.statusText).font(.callout).foregroundStyle(.secondary)
                if loginItem.needsApproval {
                    Button("打开系统登录项设置…") { loginItem.openSettings() }
                }
                if let problem = loginItem.problem {
                    Text(problem).font(.callout).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(26)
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
        .onDisappear {
            for binding in bindings { binding.cancelRecording() }
        }
    }

    private var notesSettings: some View {
        Form {
            Section("便签") {
                Toggle("启用便签", isOn: Binding(get: { notes.enabled }, set: changeNotesAvailability))
                    .disabled(notes.changingAvailability)
                if notes.changingAvailability { ProgressView("正在保存…").controlSize(.small) }
                if let problem = notes.availabilityProblem { Text(problem).foregroundStyle(.secondary) }
                if notes.enabled { Button("打开便签管理…", action: showNotes).disabled(notes.changingAvailability) }
            }
            Section("快捷键") {
                LabeledContent("当前生效", value: notesShortcut.active?.description ?? "未设置")
            }
        }
        .formStyle(.grouped)
    }

    private var menuBarSettings: some View {
        Form {
            Section("菜单栏管理") {
                Toggle("启用菜单栏管理", isOn: Binding(
                    get: { menuBar.settings.menuBarEnabled },
                    set: { menuBar.setEnabled($0) }
                ))
                LabeledContent("辅助功能权限", value: menuBar.authorized ? "已授权" : "未授权")
                LabeledContent("运行状态", value: statusText)
                Toggle("自动收起", isOn: Binding(
                    get: { menuBar.settings.menuBarAutoCollapse != false },
                    set: { menuBar.setAutoCollapse($0) }
                ))
                Stepper(value: Binding(
                    get: { menuBar.settings.menuBarCollapseDelay ?? 5 },
                    set: { menuBar.setCollapseDelay($0) }
                ), in: 2...30) {
                    LabeledContent("自动收起延时", value: "\(menuBar.settings.menuBarCollapseDelay ?? 5) 秒")
                }
                .disabled(menuBar.settings.menuBarAutoCollapse == false)
                Button("打开系统权限设置…") { menuBar.openPrivacySettings() }
                if let problem = menuBar.problem {
                    Text(problem).font(.callout).foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
    }

    private var statusText: String {
        switch menuBar.status {
        case .off: "关闭"
        case .waitingForPermission: "等待授权"
        case .ready: "就绪，规则尚未运行"
        case .running: "运行中"
        case .paused: "已暂停"
        case .needsAttention: "需处理"
        }
    }
}

private struct ShortcutPreferenceSection: View {
    @ObservedObject var binding: SettingsShortcutHandler
    let cancelOther: () -> Void

    var body: some View {
        Section(binding.title) {
            LabeledContent("当前生效", value: binding.active?.description ?? "未设置")
            if let saved = binding.saved, binding.active == nil {
                LabeledContent("已选择", value: saved.description)
            }
            if let candidate = binding.proposed {
                LabeledContent("拟分配", value: candidate.description)
            }
            if binding.recording {
                Button("取消录制") { binding.cancelRecording() }
                Text("按下组合键，或按 Esc 取消。").foregroundStyle(.secondary)
            } else {
                Button("录制快捷键…") {
                    cancelOther()
                    binding.beginRecording()
                }
            }
            if binding.proposed != nil {
                Button("应用快捷键") { binding.applyProposal() }
            }
            if binding.saved != nil {
                Button("移除快捷键") { binding.clear() }
            }
            if let message = binding.message {
                Text(message).font(.callout).foregroundStyle(.secondary)
            }
        }
    }
}
#endif

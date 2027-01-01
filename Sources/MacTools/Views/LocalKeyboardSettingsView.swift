#if os(macOS)
import MacToolsCore
import SwiftUI

struct LocalKeyboardSettingsView: View {
    @ObservedObject var keyboard: LocalKeyboardHandler
    @ObservedObject var remote: RemoteKeyboardHandler
    @ObservedObject var commands: KeyboardCommandHandler

    var body: some View {
        Form {
            if commands.preferences.requiresLegacyRecovery == true {
                Section(localized("旧版 KeySwitch 恢复")) {
                    Text(localized("请在旧版恢复并退出，或重启后核对原始键位，再启用键盘转换。"))
                        .foregroundStyle(.secondary)
                    Button(localized("已核对原始键位")) { commands.update { $0.requiresLegacyRecovery = nil } }
                }
            }
            Section(localized("键盘模式快捷键")) {
                Picker(localized("在默认状态下启用"), selection: Binding(
                    get: { commands.preferences.shortcutTarget },
                    set: { target in commands.update { $0.shortcutTarget = target } }
                )) {
                    Text(localized("本地外接键盘")).tag(KeyboardShortcutTarget.local)
                    Text(localized("远程会话")).tag(KeyboardShortcutTarget.remote)
                }
                Button(localized("恢复键盘默认"), action: commands.restoreDefault)
                if let problem = commands.problem { Text(problem).foregroundStyle(.secondary) }
            }
            Section(localized("本地键盘")) {
                LabeledContent(localized("输入监控"), value: keyboard.authorized ? localized("已授权") : localized("未授权"))
                if keyboard.authorized {
                    if !keyboard.selection.devices.isEmpty {
                        Picker(localized("外接键盘"), selection: Binding(
                            get: { keyboard.selection.selected?.id },
                            set: { keyboard.select($0) }
                        )) {
                            Text(localized("请选择")).tag(nil as UInt64?)
                            ForEach(keyboard.selection.devices) { device in
                                Text("\(device.name) · \(device.transport.rawValue)").tag(device.id as UInt64?)
                            }
                        }
                        .disabled(keyboard.refreshing || keyboard.hasMappingWork)
                    } else if !keyboard.refreshing && keyboard.problem == nil {
                        Text(localized("未找到可明确识别的 USB 或蓝牙外接键盘。")).foregroundStyle(.secondary)
                    }
                    if let device = keyboard.selection.selected {
                        LabeledContent(localized("连接方式"), value: device.transport.rawValue)
                    }
                    if keyboard.refreshing {
                        ProgressView(localized("正在读取键盘…")).controlSize(.small)
                    } else {
                        Button(localized("刷新设备")) { keyboard.refresh() }
                    }
                } else {
                    Button(localized("请求输入监控权限…")) { keyboard.requestPermission() }
                    Button(localized("打开系统权限设置…")) { keyboard.openPrivacySettings() }
                }
                if let problem = keyboard.problem {
                    Text(problem).foregroundStyle(.secondary)
                }
            }
            Section(localized("Win 与 Alt 交换")) {
                LabeledContent(localized("映射状态"), value: statusText)
                Toggle(localized("交换左侧 Win 与 Alt"), isOn: Binding(
                    get: { keyboard.swapLeft }, set: { value in commands.update { $0.swapLeft = value } }
                ))
                .disabled(keyboard.hasMappingWork)
                Toggle(localized("交换右侧 Win 与 Alt"), isOn: Binding(
                    get: { keyboard.swapRight }, set: { value in commands.update { $0.swapRight = value } }
                ))
                .disabled(keyboard.hasMappingWork)
                HStack {
                    Button(localized("应用映射")) { keyboard.apply() }
                        .buttonStyle(.borderedProminent)
                        .disabled(!keyboard.canApply)
                    Button(localized("恢复原始映射")) { keyboard.restore() }
                        .disabled(!keyboard.canRestore)
                }
                if let message = keyboard.mappingMessage {
                    Text(message).font(.callout).foregroundStyle(.secondary)
                }
            }
            Section(localized("远程会话")) {
                Text(localized("在当前 macOS 登录会话交换 Option 与 Command，本地键盘也会受到影响。"))
                    .foregroundStyle(.secondary)
                LabeledContent(localized("辅助功能"), value: remote.authorized ? localized("已授权") : localized("未授权"))
                LabeledContent(localized("转换状态"), value: remoteStatusText)
                if !remote.authorized {
                    Button(localized("打开辅助功能设置…")) { remote.openPrivacySettings() }
                }
                if remote.active {
                    Button(localized("停止会话转换")) { remote.stop() }
                } else {
                    Button(localized("启用会话转换")) { remote.start() }
                        .disabled(!remote.authorized || !remote.sessionAvailable || commands.preferences.requiresLegacyRecovery == true)
                }
                if let message = remote.problem {
                    Text(message).font(.callout).foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear {
            keyboard.setVisible(true)
            remote.refresh()
        }
        .onDisappear { keyboard.setVisible(false) }
    }

    private var statusText: String {
        switch keyboard.mappingState {
        case .ready: keyboard.remoteKeyboardActive ? localized("等待远程会话转换关闭") : localized("未应用")
        case .applying: localized("正在核验并应用…")
        case .active(let device): localized("已在 %@ 应用", device)
        case .restoring: localized("正在恢复…")
        case .needsRecovery(let device): device.map { localized("%@ 待恢复", $0) } ?? localized("待检查恢复记录")
        }
    }

    private var remoteStatusText: String {
        guard remote.sessionAvailable else { return localized("会话暂停") }
        return switch remote.state {
        case .off: localized("已关闭")
        case .starting: localized("正在启用…")
        case .running: localized("运行中")
        case .needsAttention: localized("需处理")
        }
    }
}
#endif

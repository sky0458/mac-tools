#if os(macOS)
import MacToolsCore
import SwiftUI

struct LocalKeyboardSettingsView: View {
    @ObservedObject var keyboard: LocalKeyboardHandler

    var body: some View {
        Form {
            Section("本地键盘") {
                LabeledContent("输入监控", value: keyboard.authorized ? "已授权" : "未授权")
                if keyboard.authorized {
                    if !keyboard.selection.devices.isEmpty {
                        Picker("外接键盘", selection: Binding(
                            get: { keyboard.selection.selected?.id },
                            set: { keyboard.select($0) }
                        )) {
                            Text("请选择").tag(nil as UInt64?)
                            ForEach(keyboard.selection.devices) { device in
                                Text("\(device.name) · \(device.transport.rawValue)").tag(device.id as UInt64?)
                            }
                        }
                        .disabled(keyboard.refreshing || keyboard.hasMappingWork)
                    } else if !keyboard.refreshing && keyboard.problem == nil {
                        Text("未找到可明确识别的 USB 或蓝牙外接键盘。").foregroundStyle(.secondary)
                    }
                    if let device = keyboard.selection.selected {
                        LabeledContent("连接方式", value: device.transport.rawValue)
                    }
                    if keyboard.refreshing {
                        ProgressView("正在读取键盘…").controlSize(.small)
                    } else {
                        Button("刷新设备") { keyboard.refresh() }
                    }
                } else {
                    Button("请求输入监控权限…") { keyboard.requestPermission() }
                    Button("打开系统权限设置…") { keyboard.openPrivacySettings() }
                }
                if let problem = keyboard.problem {
                    Text(problem).foregroundStyle(.secondary)
                }
            }
            Section("Win 与 Alt 交换") {
                LabeledContent("映射状态", value: statusText)
                Toggle("交换左侧 Win 与 Alt", isOn: $keyboard.swapLeft)
                    .disabled(keyboard.hasMappingWork)
                Toggle("交换右侧 Win 与 Alt", isOn: $keyboard.swapRight)
                    .disabled(keyboard.hasMappingWork)
                HStack {
                    Button("应用映射") { keyboard.apply() }
                        .buttonStyle(.borderedProminent)
                        .disabled(!keyboard.canApply)
                    Button("恢复原始映射") { keyboard.restore() }
                        .disabled(!keyboard.canRestore)
                }
                if let message = keyboard.mappingMessage {
                    Text(message).font(.callout).foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { keyboard.setVisible(true) }
        .onDisappear { keyboard.setVisible(false) }
    }

    private var statusText: String {
        switch keyboard.mappingState {
        case .ready: "未应用"
        case .applying: "正在核验并应用…"
        case .active(let device): "已在 \(device) 应用"
        case .restoring: "正在恢复…"
        case .needsRecovery(let device): device.map { "\($0) 待恢复" } ?? "待检查恢复记录"
        }
    }
}
#endif

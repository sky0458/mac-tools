#if os(macOS)
import MacToolsCore
import SwiftUI

struct VerticalScrollSettingsView: View {
    @ObservedObject var scroll: VerticalScrollHandler

    var body: some View {
        Form {
            Section("滚动方向") {
                Toggle("启用滚动修改", isOn: Binding(
                    get: { scroll.settings.enabled },
                    set: { enabled in scroll.update { $0.enabled = enabled } }
                ))
                directionPicker("鼠标纵向", keyPath: \.mouse)
                directionPicker("触控板纵向", keyPath: \.trackpad)
            }
            Section("状态") {
                LabeledContent("辅助功能", value: scroll.authorized ? "已授权" : "未授权")
                LabeledContent("运行状态", value: statusText)
                if !scroll.authorized {
                    Button("打开系统权限设置…") { scroll.openPrivacySettings() }
                } else if scroll.status == .paused || scroll.status == .needsAttention {
                    Button("恢复滚动修改") { scroll.resume() }
                }
                if let problem = scroll.problem {
                    Text(problem).foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
    }

    private func directionPicker(_ title: String, keyPath: WritableKeyPath<VerticalScrollSettings, ScrollDirection>) -> some View {
        Picker(title, selection: Binding(
            get: { scroll.settings[keyPath: keyPath] },
            set: { direction in scroll.update { $0[keyPath: keyPath] = direction } }
        )) {
            Text("保持系统").tag(ScrollDirection.system)
            Text("自然").tag(ScrollDirection.natural)
            Text("传统").tag(ScrollDirection.traditional)
            Text("反转").tag(ScrollDirection.reversed)
        }
    }

    private var statusText: String {
        switch scroll.status {
        case .off: "关闭"
        case .waitingForPermission: "等待授权"
        case .ready: "就绪"
        case .running: "运行中"
        case .paused: "已暂停"
        case .needsAttention: "需处理"
        }
    }
}
#endif

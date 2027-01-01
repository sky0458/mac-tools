#if os(macOS)
import AppKit
import SwiftUI

struct PermissionOverviewView: View {
    @StateObject private var permissions = PermissionOverviewHandler()

    var body: some View {
        Form {
            Section {
                LabeledContent(localized("辅助功能"), value: permissions.accessibilityGranted ? localized("已授权") : localized("未授权"))
                Text(localized("用于移动菜单栏项目、调整滚动方向和转换远程会话的修饰键。"))
                    .foregroundStyle(.secondary)
                Button(localized("打开辅助功能设置…")) { permissions.open(.accessibility) }
            }
            Section {
                LabeledContent(localized("输入监控"), value: permissions.inputMonitoringGranted ? localized("已授权") : localized("未授权"))
                Text(localized("用于识别你选中的外接键盘并核对它的映射。"))
                    .foregroundStyle(.secondary)
                Button(localized("打开输入监控设置…")) { permissions.open(.inputMonitoring) }
            }
            Section {
                LabeledContent(localized("自动化"), value: localized("按目标应用授权"))
                Text(localized("在启动器执行需要控制其他应用的操作时，由 macOS 请求授权。"))
                    .foregroundStyle(.secondary)
                Button(localized("打开自动化设置…")) { permissions.open(.automation) }
            }
            Section {
                Button(localized("刷新权限状态")) { permissions.refresh() }
                if let problem = permissions.problem { Text(problem).foregroundStyle(.secondary) }
            }
        }
        .formStyle(.grouped)
        .onAppear { permissions.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            permissions.refresh()
        }
    }
}
#endif

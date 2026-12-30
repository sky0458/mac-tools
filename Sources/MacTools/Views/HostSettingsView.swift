#if os(macOS)
import SwiftUI
import AppKit
import MacToolsCore

struct HostSettingsView: View {
    let version: String?
    @ObservedObject var menuBar: MenuBarAccessHandler

    var body: some View {
        TabView {
            general
                .tabItem { Label("通用", systemImage: "gearshape") }
            menuBarSettings
                .tabItem { Label("菜单栏", systemImage: "menubar.rectangle") }
        }
        .frame(width: 496, height: 330)
        .onAppear { menuBar.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            menuBar.refresh()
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

            Spacer(minLength: 0)
        }
        .padding(26)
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
#endif

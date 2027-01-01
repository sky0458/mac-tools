#if os(macOS)
import SwiftUI

struct UpdateCheckSection: View {
    let version: String?
    @StateObject private var update = UpdateCheckHandler()

    var body: some View {
        Section(localized("更新")) {
            Button(localized("检查更新…")) {
                if let version { update.check(installedVersion: version) }
            }
            .disabled(update.status == .checking || version == nil)

            switch update.status {
            case .idle: EmptyView()
            case .checking: ProgressView(localized("正在检查版本…")).controlSize(.small)
            case .current: Text(localized("当前已是最新正式版本。"))
            case .noRelease: Text(localized("暂无可下载的正式版本。"))
            case .available(let result): Link(localized("查看 MacTools %@ 下载", result.version), destination: result.page)
            case .unavailable: Text(localized("无法检查更新，请稍后重试。"))
            }
        }
        .onDisappear { update.cancel() }
    }
}
#endif

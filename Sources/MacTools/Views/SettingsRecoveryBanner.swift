#if os(macOS)
import SwiftUI

struct SettingsRecoveryBanner: View {
    @ObservedObject var recovery: SettingsRecoveryHandler
    @State private var confirming = false

    var body: some View {
        Group {
            if recovery.status != .readable || recovery.message != nil {
                VStack(alignment: .leading, spacing: 8) {
                    switch recovery.status {
                    case .readable: EmptyView()
                    case .backupAvailable:
                        Label(localized("设置无法读取，有可用备份。"), systemImage: "exclamationmark.circle")
                        Button(localized("恢复最近有效设置…")) { confirming = true }
                    case .newerSchema:
                        Label(localized("设置使用较新的格式。请使用支持该格式的 MacTools。"), systemImage: "exclamationmark.circle")
                    case .unavailable:
                        Label(localized("设置无法读取。请检查应用数据目录。"), systemImage: "exclamationmark.circle")
                    }
                    if let message = recovery.message { Text(message).foregroundStyle(.secondary) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 9))
                .padding([.horizontal, .top], 14)
            }
        }
        .confirmationDialog(localized("恢复最近有效设置？"), isPresented: $confirming, titleVisibility: .visible) {
            Button(localized("恢复")) { recovery.restore() }
            Button(localized("取消"), role: .cancel) {}
        } message: {
            Text(localized("应用会先将当前文件保存到恢复目录。"))
        }
    }
}
#endif

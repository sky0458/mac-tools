#if os(macOS)
import SwiftUI

struct HostSettingsView: View {
    let version: String?

    var body: some View {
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
        .frame(width: 480, height: 240, alignment: .topLeading)
    }
}
#endif

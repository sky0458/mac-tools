#if os(macOS)
import MacToolsCore
import SwiftUI

struct LauncherItemShortcutSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var launcher: LauncherHandler
    let item: LauncherItem
    let recorder: ShortcutRecorder

    @State private var recording = false
    @State private var candidate: Shortcut?
    @State private var captureProblem: String?

    private var saved: Shortcut? { launcher.library?.item(id: item.id)?.shortcut }
    private var active: Shortcut? { launcher.activeShortcuts[item.id] }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(item.name).font(.headline)
            LabeledContent(localized("已保存"), value: saved?.displayDescription ?? localized("无"))
            LabeledContent(localized("当前生效"), value: active?.displayDescription ?? localized("无"))
            if let candidate {
                LabeledContent(localized("待保存"), value: candidate.displayDescription)
            }
            if let problem = captureProblem ?? launcher.shortcutProblems[item.id] {
                Text(problem).foregroundStyle(.secondary)
            }
            HStack {
                Button(recording ? localized("取消录制") : localized("录制快捷键…")) {
                    if recording {
                        recorder.stop()
                        recording = false
                    } else {
                        capture()
                    }
                }
                .disabled(launcher.working)
                Button(localized("移除")) {
                    candidate = nil
                    launcher.setShortcut(nil, for: item)
                }
                .disabled((saved == nil && active == nil) || launcher.working || recording)
                Spacer()
                Button(localized("完成")) { dismiss() }
                Button(localized("保存")) {
                    if let candidate { launcher.setShortcut(candidate, for: item) }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(candidate == nil || launcher.working || recording)
            }
        }
        .padding(20)
        .frame(width: 365)
        .onChange(of: active) { _, newValue in
            if newValue == candidate { candidate = nil }
        }
        .onDisappear { recorder.stop() }
    }

    private func capture() {
        candidate = nil
        captureProblem = nil
        recording = recorder.start { shortcut in
            recording = false
            if let shortcut {
                if shortcut.isValid {
                    candidate = shortcut
                } else {
                    captureProblem = localized("请按住修饰键，再按一个键。")
                }
            }
        }
        if !recording { captureProblem = localized("无法开始录制。") }
    }
}
#endif

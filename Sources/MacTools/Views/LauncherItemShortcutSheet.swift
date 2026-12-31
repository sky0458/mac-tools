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
            LabeledContent("已保存", value: saved?.description ?? "无")
            LabeledContent("当前生效", value: active?.description ?? "无")
            if let candidate {
                LabeledContent("待保存", value: candidate.description)
            }
            if let problem = captureProblem ?? launcher.shortcutProblems[item.id] {
                Text(problem).foregroundStyle(.secondary)
            }
            HStack {
                Button(recording ? "取消录制" : "录制快捷键…") {
                    if recording {
                        recorder.stop()
                        recording = false
                    } else {
                        capture()
                    }
                }
                .disabled(launcher.working)
                Button("移除") {
                    candidate = nil
                    launcher.setShortcut(nil, for: item)
                }
                .disabled((saved == nil && active == nil) || launcher.working || recording)
                Spacer()
                Button("完成") { dismiss() }
                Button("保存") {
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
                    captureProblem = "请按住修饰键，再按一个键。"
                }
            }
        }
        if !recording { captureProblem = "无法开始录制。" }
    }
}
#endif

#if os(macOS)
import AppKit
import MacToolsCore
import SwiftUI

struct VerticalScrollSettingsView: View {
    @ObservedObject var scroll: VerticalScrollHandler
    @State private var reading: ScrollTrialReading?

    var body: some View {
        Form {
            Section("滚动方向") {
                Toggle("启用滚动修改", isOn: Binding(
                    get: { scroll.settings.enabled },
                    set: { enabled in scroll.update { $0.enabled = enabled } }
                ))
            }
            Section("鼠标") {
                directionPicker(keyPath: \.mouse)
                horizontalPicker(keyPath: \.mouseHorizontal)
                stepControls(keyPath: \.mouseStep, current: scroll.settings.effectiveMouseStep)
            }
            Section("触控板") {
                directionPicker(keyPath: \.trackpad)
                horizontalPicker(keyPath: \.trackpadHorizontal)
                stepControls(keyPath: \.trackpadStep, current: scroll.settings.effectiveTrackpadStep)
            }
            ScrollDeviceSettingsView(scroll: scroll)
            ScrollApplicationSettingsView(scroll: scroll)
            Section("测试滚动") {
                ZStack {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(.quaternary.opacity(0.65))
                    Label("在此处滚动", systemImage: "arrow.up.and.down.and.arrow.left.and.right")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.secondary)
                    ScrollTrialSurface(sourceName: scroll.sourceName(of:)) { reading = $0 }
                        .accessibilityHidden(true)
                }
                .frame(height: 62)
                if let reading {
                    LabeledContent("来源", value: reading.source ?? "未识别")
                    LabeledContent("最后收到的事件", value: reading.precise ? "平滑滚动" : "离散滚动")
                    LabeledContent("横向", value: reading.horizontal.formatted(.number.precision(.fractionLength(0...2))))
                    LabeledContent("纵向", value: reading.vertical.formatted(.number.precision(.fractionLength(0...2))))
                } else {
                    Text("横向和纵向的滚动结果会显示在这里。").foregroundStyle(.secondary)
                }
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

    private func directionPicker(keyPath: WritableKeyPath<VerticalScrollSettings, ScrollDirection>) -> some View {
        Picker("纵向", selection: Binding(
            get: { scroll.settings[keyPath: keyPath] },
            set: { direction in scroll.update { $0[keyPath: keyPath] = direction } }
        )) {
            Text("保持系统").tag(ScrollDirection.system)
            Text("自然").tag(ScrollDirection.natural)
            Text("传统").tag(ScrollDirection.traditional)
            Text("反转").tag(ScrollDirection.reversed)
        }
    }

    private func horizontalPicker(keyPath: WritableKeyPath<VerticalScrollSettings, ScrollDirection?>) -> some View {
        Picker("横向", selection: Binding(
            get: { scroll.settings[keyPath: keyPath] },
            set: { direction in scroll.update { $0[keyPath: keyPath] = direction } }
        )) {
            Text("跟随纵向").tag(nil as ScrollDirection?)
            Text("保持系统").tag(ScrollDirection.system as ScrollDirection?)
            Text("自然").tag(ScrollDirection.natural as ScrollDirection?)
            Text("传统").tag(ScrollDirection.traditional as ScrollDirection?)
            Text("反转").tag(ScrollDirection.reversed as ScrollDirection?)
        }
    }

    @ViewBuilder
    private func stepControls(
        keyPath: WritableKeyPath<VerticalScrollSettings, DiscreteScrollStep?>, current: DiscreteScrollStep
    ) -> some View {
        Toggle("调整离散步长", isOn: Binding(
            get: { current.enabled },
            set: { enabled in
                var choice = current
                choice.enabled = enabled
                scroll.update { $0[keyPath: keyPath] = choice }
            }
        ))
        if current.enabled {
            Stepper(value: Binding(
                get: { min(30, max(1, current.lines)) },
                set: { lines in
                    var choice = current
                    choice.lines = lines
                    scroll.update { $0[keyPath: keyPath] = choice }
                }
            ), in: 1...30) {
                LabeledContent(current.verticalOnly == true ? "每格纵向滚动" : "每格滚动", value: "\(current.lines) 行")
            }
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

private struct ScrollTrialReading {
    let horizontal: Double
    let vertical: Double
    let precise: Bool
    let source: String?
}

/// The surface reads the event delivered to this view and leaves the rest of the settings form scrollable.
private struct ScrollTrialSurface: NSViewRepresentable {
    let sourceName: (CGEvent) -> String?
    let report: (ScrollTrialReading) -> Void

    func makeNSView(context: Context) -> Surface { Surface(frame: .zero) }

    func updateNSView(_ view: Surface, context: Context) {
        view.report = report
        view.sourceName = sourceName
    }

    final class Surface: NSView {
        var report: ((ScrollTrialReading) -> Void)?
        var sourceName: ((CGEvent) -> String?)?

        override func scrollWheel(with event: NSEvent) {
            report?(ScrollTrialReading(
                horizontal: event.scrollingDeltaX,
                vertical: event.scrollingDeltaY,
                precise: event.hasPreciseScrollingDeltas,
                source: event.cgEvent.flatMap { sourceName?($0) }
            ))
        }
    }
}
#endif

#if os(macOS)
import MacToolsCore
import SwiftUI

struct ScrollDeviceSettingsView: View {
    @ObservedObject var scroll: VerticalScrollHandler

    var body: some View {
        Section {
            if sources.isEmpty {
                Text("启用滚动修改并滚动一次，即可发现设备。")
                    .foregroundStyle(.secondary)
            }
            ForEach(sources) { source in
                ScrollDeviceRuleRow(source: source, saved: scroll.settings.devices?[source.id] ?? ScrollDeviceRule(),
                                    imported: scroll.settings.deviceVariants?[source.id], clearImport: {
                    scroll.clearImportedDeviceRule(for: source.id)
                }) { rule in
                    scroll.setDeviceRule(rule, for: source.id)
                }
            }
            Button("刷新设备状态") { scroll.refreshDeviceSources() }
                .disabled(scroll.status != .running)
        } header: {
            Text("物理设备")
        } footer: {
            if !sources.isEmpty {
                Text("型号相同且没有可识别序列号的设备可能共用规则。")
            }
        }
    }

    private var sources: [VerticalScrollHandler.DeviceSource] {
        var sources = scroll.deviceSources
        let observed = Set(sources.map(\.id))
        let saved = Set((scroll.settings.devices ?? [:]).keys).union((scroll.settings.deviceVariants ?? [:]).keys)
        for id in saved.sorted() where !observed.contains(id) {
            let imported = scroll.settings.deviceVariants?[id]
            let name = scroll.settings.devices?[id]?.reportedName ?? imported?.discrete?.reportedName
                ?? imported?.continuous?.reportedName ?? "已保存设备"
            sources.append(.init(id: id, name: name, kind: nil, active: false))
        }
        return sources
    }
}

private struct ScrollDeviceRuleRow: View {
    let source: VerticalScrollHandler.DeviceSource
    let saved: ScrollDeviceRule
    let imported: ScrollSourceVariants<ScrollDeviceRule>?
    let clearImport: () -> Void
    let save: (ScrollDeviceRule) -> Void
    @State private var draft: ScrollDeviceRule

    init(
        source: VerticalScrollHandler.DeviceSource,
        saved: ScrollDeviceRule,
        imported: ScrollSourceVariants<ScrollDeviceRule>?,
        clearImport: @escaping () -> Void,
        save: @escaping (ScrollDeviceRule) -> Void
    ) {
        self.source = source
        self.saved = saved
        self.imported = imported
        self.clearImport = clearImport
        self.save = save
        _draft = State(initialValue: saved)
    }

    var body: some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 10) {
                if let imported {
                    ScrollImportedRuleNotice(continuous: imported.continuous != nil, discrete: imported.discrete != nil,
                                             clear: clearImport)
                }
                TextField("显示名称", text: Binding(
                    get: { draft.alias ?? "" },
                    set: { draft.alias = $0.isEmpty ? nil : $0 }
                ), prompt: Text(source.name))
                Picker("纵向", selection: $draft.vertical) {
                    Text("使用类别设置").tag(nil as ScrollDirection?)
                    Text("保持系统").tag(ScrollDirection.system as ScrollDirection?)
                    Text("自然").tag(ScrollDirection.natural as ScrollDirection?)
                    Text("传统").tag(ScrollDirection.traditional as ScrollDirection?)
                    Text("反转").tag(ScrollDirection.reversed as ScrollDirection?)
                }
                Picker("横向", selection: $draft.horizontal) {
                    Text("使用类别设置").tag(ScrollDeviceHorizontalDirection.inherit)
                    Text("跟随设备纵向").tag(ScrollDeviceHorizontalDirection.followVertical)
                    Text("保持系统").tag(ScrollDeviceHorizontalDirection.system)
                    Text("自然").tag(ScrollDeviceHorizontalDirection.natural)
                    Text("传统").tag(ScrollDeviceHorizontalDirection.traditional)
                    Text("反转").tag(ScrollDeviceHorizontalDirection.reversed)
                }
                Toggle("单独设置离散步长", isOn: Binding(
                    get: { draft.step != nil },
                    set: { draft.step = $0 ? DiscreteScrollStep(enabled: true, lines: 3) : nil }
                ))
                if let step = draft.step {
                    Toggle("调整离散步长", isOn: Binding(
                        get: { step.enabled },
                        set: { draft.step = DiscreteScrollStep(enabled: $0, lines: step.lines) }
                    ))
                    if step.enabled {
                        Stepper(value: Binding(
                            get: { min(30, max(1, step.lines)) },
                            set: { draft.step = DiscreteScrollStep(enabled: true, lines: $0) }
                        ), in: 1...30) {
                            LabeledContent("每格滚动", value: "\(step.lines) 行")
                        }
                    }
                }
                HStack {
                    Button("保存规则") { save(draft) }
                        .disabled(draft == saved)
                    Button("重置规则") {
                        draft = ScrollDeviceRule()
                        save(draft)
                    }
                    .disabled(draft == ScrollDeviceRule() && saved == ScrollDeviceRule())
                }
            }
            .padding(.vertical, 8)
        } label: {
            LabeledContent(imported?.discrete?.alias ?? imported?.continuous?.alias ?? saved.alias ?? source.name,
                           value: statusText)
                .help(source.name)
        }
        .onChange(of: saved) { _, latest in draft = latest }
    }

    private var statusText: String {
        guard source.active else { return "离线" }
        return switch source.kind {
        case .mouse: "鼠标 · 已识别"
        case .trackpad: "触控板 · 已识别"
        case nil: "已识别"
        }
    }
}
#endif

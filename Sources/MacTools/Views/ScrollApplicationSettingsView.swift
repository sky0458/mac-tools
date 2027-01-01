#if os(macOS)
import MacToolsCore
import SwiftUI

struct ScrollApplicationSettingsView: View {
    @ObservedObject var scroll: VerticalScrollHandler

    var body: some View {
        Section(localized("应用滚动来源")) {
            if sources.isEmpty {
                Text(localized("启用滚动修改后，发出滚动事件的应用会出现在这里。"))
                    .foregroundStyle(.secondary)
            }
            ForEach(sources) { source in
                ScrollApplicationRuleRow(source: source, saved: scroll.settings.applications?[source.id] ?? ScrollApplicationRule(),
                                         imported: scroll.settings.applicationVariants?[source.id], clearImport: {
                    scroll.clearImportedApplicationRule(for: source.id)
                }) { rule in
                    scroll.setApplicationRule(rule, for: source.id)
                }
            }
            LabeledContent(localized("未识别来源"), value: localized("保持系统"))
        }
    }

    private var sources: [VerticalScrollHandler.ApplicationSource] {
        var sources = scroll.applicationSources
        let observed = Set(sources.map(\.id))
        let saved = Set((scroll.settings.applications ?? [:]).keys).union((scroll.settings.applicationVariants ?? [:]).keys)
        for id in saved.sorted() where !observed.contains(id) {
            sources.append(.init(id: id, name: id, active: false))
        }
        return sources
    }
}

private struct ScrollApplicationRuleRow: View {
    let source: VerticalScrollHandler.ApplicationSource
    let saved: ScrollApplicationRule
    let imported: ScrollSourceVariants<ScrollApplicationRule>?
    let clearImport: () -> Void
    let save: (ScrollApplicationRule) -> Void
    @State private var draft: ScrollApplicationRule

    init(
        source: VerticalScrollHandler.ApplicationSource,
        saved: ScrollApplicationRule,
        imported: ScrollSourceVariants<ScrollApplicationRule>?,
        clearImport: @escaping () -> Void,
        save: @escaping (ScrollApplicationRule) -> Void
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
                TextField(localized("显示名称"), text: Binding(
                    get: { draft.alias ?? "" },
                    set: { draft.alias = $0.isEmpty ? nil : $0 }
                ), prompt: Text(source.name))
                Picker(localized("纵向"), selection: $draft.vertical) {
                    Text(localized("保持系统")).tag(ScrollApplicationDirection.system)
                    Text(localized("反转")).tag(ScrollApplicationDirection.reversed)
                }
                Picker(localized("横向"), selection: $draft.horizontal) {
                    Text(localized("跟随纵向")).tag(nil as ScrollApplicationDirection?)
                    Text(localized("保持系统")).tag(ScrollApplicationDirection.system as ScrollApplicationDirection?)
                    Text(localized("反转")).tag(ScrollApplicationDirection.reversed as ScrollApplicationDirection?)
                }
                Toggle(localized("调整离散步长"), isOn: Binding(
                    get: { draft.step?.enabled == true },
                    set: { draft.step = DiscreteScrollStep(enabled: $0, lines: draft.step?.lines ?? 3) }
                ))
                if let step = draft.step, step.enabled {
                    Stepper(value: Binding(
                        get: { min(30, max(1, step.lines)) },
                        set: { draft.step = DiscreteScrollStep(enabled: true, lines: $0) }
                    ), in: 1...30) {
                        LabeledContent(localized("每格滚动"), value: localized("%@ 行", step.lines.formatted()))
                    }
                }
                HStack {
                    Button(localized("保存规则")) { save(draft) }
                        .disabled(draft == saved)
                    Button(localized("重置规则")) {
                        draft = ScrollApplicationRule()
                        save(draft)
                    }
                    .disabled(draft == ScrollApplicationRule() && saved == ScrollApplicationRule())
                }
            }
            .padding(.vertical, 8)
        } label: {
            LabeledContent(imported?.discrete?.alias ?? imported?.continuous?.alias ?? saved.alias ?? source.name,
                           value: source.active ? localized("已识别") : localized("离线"))
                .help(source.name)
        }
        .onChange(of: saved) { _, latest in draft = latest }
    }
}

struct ScrollImportedRuleNotice: View {
    let continuous: Bool
    let discrete: Bool
    let clear: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(continuous && discrete ? localized("来自 Scroll Reverser · 平滑与离散") :
                    continuous ? localized("来自 Scroll Reverser · 平滑") : localized("来自 Scroll Reverser · 离散"))
                .foregroundStyle(.secondary)
            Button(localized("移除来源的导入规则"), action: clear)
        }
        .font(.callout)
    }
}
#endif

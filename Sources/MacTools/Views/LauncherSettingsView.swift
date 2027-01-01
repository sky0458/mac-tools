#if os(macOS)
import AppKit
import MacToolsCore
import SwiftUI
import UniformTypeIdentifiers

struct LauncherSettingsView: View {
    private enum Editor: Identifiable {
        case newGroup
        case group(String)
        case item(String)
        case shortcut(LauncherItem)
        case website(String)

        var id: String {
            switch self {
            case .newGroup: "new"
            case .group(let id): "group-\(id)"
            case .item(let id): "item-\(id)"
            case .shortcut(let item): "shortcut-\(item.id)"
            case .website(let group): "website-\(group)"
            }
        }

        var title: String {
            switch self {
            case .newGroup: localized("新建分组")
            case .group: localized("重命名分组")
            case .item: localized("重命名项目")
            case .shortcut: localized("项目快捷键")
            case .website: localized("添加网站")
            }
        }
    }

    private struct Removal {
        let name: String
        let edit: LauncherLibrary.Edit
    }

    @ObservedObject var launcher: LauncherHandler
    let changeAvailability: (Bool) -> Void
    let shortcutRecorder: ShortcutRecorder
    @State private var selectedGroup: String?
    @State private var editor: Editor?
    @State private var draftName = ""
    @State private var removal: Removal?
    @State private var showingSnapshots = false

    private var groups: [LauncherGroup] { launcher.library?.groups ?? [] }
    private var currentGroup: LauncherGroup? { groups.first { $0.id == selectedGroup } }

    var body: some View {
        Form {
            Section(localized("启动器")) {
                Toggle(localized("启用启动器"), isOn: Binding(get: { launcher.enabled }, set: changeAvailability))
                    .disabled(launcher.changingAvailability)
                if launcher.changingAvailability { ProgressView(localized("正在保存…")).controlSize(.small) }
                if let problem = launcher.availabilityProblem { Text(problem).foregroundStyle(.secondary) }
            }
            if launcher.enabled { catalog.disabled(launcher.changingAvailability) }
        }
        .formStyle(.grouped)
        .onAppear { loadCatalog() }
        .onChange(of: launcher.enabled) { _, _ in loadCatalog() }
        .onChange(of: groups.map(\.id)) { _, _ in reconcileGroup() }
        .sheet(item: $editor) { selection in
            if case .shortcut(let item) = selection {
                LauncherItemShortcutSheet(launcher: launcher, item: item, recorder: shortcutRecorder)
            } else {
                nameSheet(selection)
            }
        }
        .sheet(isPresented: $showingSnapshots) {
            LauncherSnapshotsSheet(launcher: launcher)
        }
        .confirmationDialog(
            localized("移除「%@」？", removal?.name ?? ""),
            isPresented: Binding(get: { removal != nil }, set: { if !$0 { removal = nil } }),
            titleVisibility: .visible
        ) {
            if let removal {
                Button(localized("移除"), role: .destructive) { launcher.edit(removal.edit) }
            }
        }
    }

    private func loadCatalog() {
        guard launcher.enabled else { return }
        launcher.loadIfNeeded()
        reconcileGroup()
    }

    private var catalog: some View {
        Group {
            if launcher.library != nil {
                groupControls
                    .disabled(launcher.working)
                if let group = currentGroup {
                    Section(group.name) {
                        ForEach(Array(group.items.enumerated()), id: \.element.id) { index, item in
                            itemRow(item, at: index, in: group)
                        }
                        Menu(localized("添加项目…")) {
                            Button(localized("应用…")) { chooseLocalTarget(for: group.id, applicationsOnly: true) }
                            Button(localized("文件或文件夹…")) { chooseLocalTarget(for: group.id, applicationsOnly: false) }
                            Button(localized("网站…")) { beginEdit(.website(group.id), name: "") }
                            Button(localized("脚本…")) { chooseScript(for: group.id) }
                            Menu(localized("系统操作")) {
                                ForEach(LauncherSystemAction.allCases, id: \.self) { action in
                                    Button(action.title) { launcher.addSystemAction(action, name: action.title, group: group.id) }
                                }
                            }
                        }
                    }
                    .disabled(launcher.working)
                    .dropDestination(for: URL.self) { urls, _ in launcher.addTargets(urls, group: group.id) }
                }
            }
            if launcher.working {
                ProgressView(localized("正在处理…")).controlSize(.small)
            }
            if let problem = launcher.problem {
                Section {
                    Text(problem).foregroundStyle(.secondary)
                    Button(localized("刷新项目库")) { launcher.reload() }
                }
            } else if let notice = launcher.notice {
                Text(notice).foregroundStyle(.secondary)
            }
            Section(localized("界面")) {
                Picker(localized("结果布局"), selection: Binding(
                    get: { launcher.library?.layout ?? .grid },
                    set: { launcher.edit(.setLayout($0)) }
                )) {
                    Text(localized("网格")).tag(LauncherLibrary.Layout.grid)
                    Text(localized("列表")).tag(LauncherLibrary.Layout.list)
                }
                .disabled(launcher.working || launcher.library == nil)
                Picker(localized("结果排序"), selection: Binding(
                    get: { launcher.library?.sort ?? .libraryOrder },
                    set: { launcher.edit(.setSort($0)) }
                )) {
                    ForEach(LauncherLibrary.Sort.allCases, id: \.self) { sort in Text(sort.title).tag(sort) }
                }
                .disabled(launcher.working || launcher.library == nil)
                Picker(localized("面板位置"), selection: panelOptions.position) {
                    Text(localized("居中")).tag(LauncherPanelOptions.Position.center)
                    Text(localized("靠上")).tag(LauncherPanelOptions.Position.upper)
                }
                .disabled(launcher.working || launcher.library == nil)
                Toggle(localized("面板失焦时收起"), isOn: panelOptions.hidesOnFocusLoss)
                    .disabled(launcher.working || launcher.library == nil)
                Toggle(localized("打开项目后收起"), isOn: panelOptions.closesAfterOpen)
                    .disabled(launcher.working || launcher.library == nil)
                Toggle(localized("同时搜索已安装应用"), isOn: Binding(
                    get: { launcher.library?.includesInstalledApplications ?? false },
                    set: { launcher.edit(.setInstalledApplications($0)) }
                ))
                .disabled(launcher.working || launcher.library == nil)
            }
            Section(localized("备份")) {
                Button(localized("管理启动器快照…")) { showingSnapshots = true }
            }
        }
    }

    private var panelOptions: Binding<LauncherPanelOptions> {
        Binding(get: { launcher.library?.panelOptions ?? LauncherPanelOptions() },
                set: { launcher.edit(.setPanelOptions($0)) })
    }

    private func nameSheet(_ selection: Editor) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(selection.title).font(.headline)
            TextField(fieldLabel(selection), text: $draftName)
            HStack {
                Spacer(minLength: 0)
                Button(localized("取消")) { editor = nil }.keyboardShortcut(.cancelAction)
                Button(localized("保存")) { save(selection) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(draftName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 315)
    }

    private var groupControls: some View {
        Section(localized("分组")) {
            if !groups.isEmpty {
                Picker(localized("正在管理"), selection: $selectedGroup) {
                    Text(localized("请选择分组")).tag(nil as String?)
                    ForEach(groups) { group in Text(group.name).tag(Optional(group.id)) }
                }
            }
            HStack {
                Button(localized("新建分组…")) { beginEdit(.newGroup, name: "") }
                if let group = currentGroup, let index = groups.firstIndex(where: { $0.id == group.id }) {
                    Menu(localized("管理分组")) {
                        Button(localized("重命名…")) { beginEdit(.group(group.id), name: group.name) }
                        Button(localized("上移")) { launcher.edit(.reorderGroup(id: group.id, by: -1)) }
                            .disabled(index == 0)
                        Button(localized("下移")) { launcher.edit(.reorderGroup(id: group.id, by: 1)) }
                            .disabled(index == groups.count - 1)
                        Divider()
                        Button(localized("移除分组及项目…"), role: .destructive) {
                            removal = Removal(name: group.name, edit: .removeGroup(group.id))
                        }
                    }
                }
            }
        }
    }

    private func itemRow(_ item: LauncherItem, at index: Int, in group: LauncherGroup) -> some View {
        LabeledContent(item.name) {
            HStack {
                if item.isPinned {
                    Image(systemName: "pin.fill").foregroundStyle(.secondary).accessibilityLabel(localized("已置顶"))
                }
                if case .script(let script) = item.target, script.reviewedDigest == nil {
                    Text(localized("待核验")).foregroundStyle(.secondary)
                } else if case .system(_, let reviewed) = item.target, !reviewed {
                    Text(localized("待核验")).foregroundStyle(.secondary)
                } else if item.target.requiresLocation {
                    Text(localized("待定位")).foregroundStyle(.secondary)
                } else if launcher.unavailableItems.contains(item.id) {
                    Text(localized("不可用")).foregroundStyle(.secondary)
                } else if let shortcut = launcher.activeShortcuts[item.id] {
                    Text(shortcut.description).foregroundStyle(.secondary)
                }
                if launcher.library?.sort == .usage {
                    Text(localized("%@ 次", item.usageCount.formatted())).monospacedDigit().foregroundStyle(.secondary)
                }
                itemMenu(item, at: index, in: group)
            }
        }
    }

    private func itemMenu(_ item: LauncherItem, at index: Int, in group: LauncherGroup) -> some View {
        Menu {
            Button(item.isPinned ? localized("取消置顶") : localized("置顶")) {
                launcher.edit(.setPinned(item: item.id, pinned: !item.isPinned))
            }
            Button(localized("重命名…")) { beginEdit(.item(item.id), name: item.name) }
            Button(localized("快捷键…")) { editor = .shortcut(item) }
            if item.target.kind != .website, item.target.kind != .system {
                Button(localized("重新定位…")) { chooseLocation(for: item) }
            }
            if case .script(let script) = item.target {
                Button(localized("在访达中显示")) { NSWorkspace.shared.activateFileViewerSelecting([script.reference.location]) }
                Button(localized("核验脚本…")) { confirmScriptReview(item, script: script) }
            }
            if case .system(let action, let reviewed) = item.target, !reviewed {
                Button(localized("核验系统操作…")) { confirmSystemReview(item, action: action) }
            }
            Button(localized("上移")) { launcher.edit(.reorderItem(id: item.id, by: -1)) }.disabled(index == 0)
            Button(localized("下移")) { launcher.edit(.reorderItem(id: item.id, by: 1)) }.disabled(index == group.items.count - 1)
            if groups.count > 1 {
                Menu(localized("移动到")) {
                    ForEach(groups.filter { $0.id != group.id }) { target in
                        Button(target.name) { launcher.edit(.moveItem(id: item.id, toGroup: target.id)) }
                    }
                }
            }
            Divider()
            Button(localized("移除项目…"), role: .destructive) {
                removal = Removal(name: item.name, edit: .removeItem(item.id))
            }
        } label: {
            Image(systemName: "ellipsis.circle")
                .accessibilityLabel(localized("管理 %@", item.name))
        }
        .menuStyle(.borderlessButton)
    }

    private func reconcileGroup() {
        if currentGroup == nil { selectedGroup = groups.first?.id }
    }

    private func beginEdit(_ selection: Editor, name: String) {
        draftName = name
        editor = selection
    }

    private func fieldLabel(_ selection: Editor) -> LocalizedStringKey {
        if case .website = selection { return localized("网站地址") }
        return localized("名称")
    }

    private func save(_ selection: Editor) {
        switch selection {
        case .newGroup: launcher.edit(.addGroup(id: UUID().uuidString, name: draftName))
        case .group(let id): launcher.edit(.renameGroup(id: id, name: draftName))
        case .item(let id): launcher.edit(.renameItem(id: id, name: draftName))
        case .website(let group): launcher.addWebsite(draftName, group: group)
        case .shortcut: break
        }
        editor = nil
    }

    private func chooseLocalTarget(for group: String, applicationsOnly: Bool) {
        let panel = NSOpenPanel()
        if applicationsOnly { panel.allowedContentTypes = [.applicationBundle] }
        panel.canChooseDirectories = !applicationsOnly
        panel.allowsMultipleSelection = true
        panel.prompt = localized("添加")
        if panel.runModal() == .OK {
            launcher.addTargets(panel.urls, group: group)
        }
    }

    private func chooseLocation(for item: LauncherItem) {
        let panel = NSOpenPanel()
        switch item.target.kind {
        case .application: panel.allowedContentTypes = [.applicationBundle]
        case .file: break
        case .script: break
        case .folder:
            panel.canChooseFiles = false
            panel.canChooseDirectories = true
        case .website, .system: return
        }
        panel.allowsMultipleSelection = false
        panel.prompt = localized("定位")
        if panel.runModal() == .OK, let url = panel.url {
            launcher.rebind(item, to: url)
        }
    }

    private func chooseScript(for group: String) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.prompt = localized("添加脚本")
        if panel.runModal() == .OK, let url = panel.url {
            launcher.addScript(url, group: group)
        }
    }

    private func confirmScriptReview(_ item: LauncherItem, script: LauncherScript) {
        let alert = NSAlert()
        alert.messageText = localized("核验脚本「%@」", item.name)
        alert.informativeText = localized("检查此文件后，可允许启动器运行当前内容。\n%@", script.reference.location.path)
        alert.addButton(withTitle: localized("取消"))
        alert.addButton(withTitle: localized("标记为已核验"))
        if alert.runModal() == .alertSecondButtonReturn { launcher.reviewScript(item) }
    }

    private func confirmSystemReview(_ item: LauncherItem, action: LauncherSystemAction) {
        let alert = NSAlert()
        alert.messageText = localized("核验「%@」", action.title)
        alert.informativeText = localized("此项目将执行所列 macOS 操作。")
        alert.addButton(withTitle: localized("取消"))
        alert.addButton(withTitle: localized("标记为已核验"))
        if alert.runModal() == .alertSecondButtonReturn { launcher.reviewSystemAction(item) }
    }
}

extension LauncherSystemAction {
    var title: String {
        switch self {
        case .sleep: localized("睡眠")
        case .sleepDisplay: localized("显示器睡眠")
        case .restart: localized("重新启动 Mac")
        case .shutDown: localized("关闭 Mac")
        case .logOut: localized("退出登录")
        case .emptyTrash: localized("清空废纸篓")
        }
    }
}

extension LauncherLibrary.Sort {
    var title: String {
        switch self {
        case .libraryOrder: localized("项目库顺序")
        case .name: localized("名称")
        case .usage: localized("使用频次")
        }
    }
}
#endif

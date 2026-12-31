#if os(macOS)
import MacToolsCore
import SwiftUI

struct LauncherSnapshotsSheet: View {
    private enum Action {
        case refresh
        case create
        case preview(String)
    }

    @Environment(\.dismiss) private var dismiss
    @ObservedObject var launcher: LauncherHandler
    @State private var listing: LauncherSnapshotListing?
    @State private var preview: LauncherRestorePreview?
    @State private var updating = false
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("启动器快照").font(.title3.weight(.semibold))
                Spacer()
                Button("刷新", systemImage: "arrow.clockwise") { Task { await update(.refresh) } }
                    .labelStyle(.iconOnly)
                Button("创建快照") { Task { await update(.create) } }
            }
            .disabled(updating || launcher.working)

            if let listing, !listing.snapshots.isEmpty {
                List(listing.snapshots) { snapshot in
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(snapshot.date, format: .dateTime.year().month().day().hour().minute())
                            Text(details(snapshot))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("预览") { Task { await update(.preview(snapshot.id)) } }
                            .accessibilityLabel("预览 \(snapshot.date.formatted()) 的快照")
                            .disabled(updating || launcher.working)
                    }
                    .padding(.vertical, 3)
                }
                .listStyle(.inset)
                .frame(height: 205)
            } else if updating {
                ProgressView("正在读取快照…").controlSize(.small)
                    .frame(maxWidth: .infinity, minHeight: 86)
            } else if listing != nil {
                ContentUnavailableView("暂无快照", systemImage: "clock.arrow.circlepath")
                    .frame(minHeight: 96)
            }

            if let preview { restoreDetails(preview) }
            if let count = listing?.unreadableCount, count > 0 {
                Text("有 \(count) 份快照无法读取，文件已保留。").font(.caption).foregroundStyle(.secondary)
            }
            if let problem { Text(problem).foregroundStyle(.secondary) }

            HStack {
                Spacer()
                Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction)
                if let preview {
                    Button("恢复此快照", role: .destructive) {
                        launcher.restoreSnapshot(preview) { success in
                            self.preview = nil
                            if success {
                                Task { await update(.refresh) }
                            } else {
                                problem = launcher.problem
                            }
                        }
                    }
                    .disabled(updating || launcher.working || !preview.hasChanges)
                }
            }
        }
        .padding(20)
        .frame(width: 465)
        .task { await update(.refresh) }
    }

    private func restoreDetails(_ preview: LauncherRestorePreview) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("恢复预览").font(.headline)
            if preview.currentFileIsDamaged {
                Text("当前文件无法读取。恢复前会将原文件保存到 Recovery 目录。")
            } else if preview.hasChanges {
                Text("新增 \(preview.addedItems) 项，移除 \(preview.removedItems) 项，更新 \(preview.changedItems) 项。")
                if preview.changesGroupLayout {
                    Text("恢复分组和顺序（\(preview.currentGroupCount ?? 0) → \(preview.snapshot.groupCount) 组）。")
                }
                if preview.changesPanelLayout {
                    Text(preview.restoredLayout == .grid ? "结果切换为网格。" : "结果切换为列表。")
                }
                if preview.changesSort { Text("排序切换为「\(preview.restoredSort.title)」。") }
                if preview.changesPanelOptions { Text("应用快照中的面板位置和显隐设置。") }
                if preview.changesApplicationDirectory { Text("应用快照中的应用目录搜索设置。") }
                Text("恢复前会保存当前项目库。")
            } else {
                Text("此快照与当前项目库一致。")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 9))
    }

    private func details(_ snapshot: LauncherSnapshot) -> String {
        let label = switch snapshot.kind {
        case .daily: "每日基线"
        case .manual: "手动"
        case .beforeRestore: "恢复前"
        case .beforeImport: "导入前"
        }
        return "\(label) · \(snapshot.groupCount) 组 · \(snapshot.itemCount) 项"
    }

    private func update(_ action: Action) async {
        guard !updating else { return }
        updating = true
        problem = nil
        preview = nil
        defer { updating = false }
        do {
            switch action {
            case .refresh: listing = try await launcher.snapshots()
            case .create: listing = try await launcher.createSnapshot()
            case .preview(let id): preview = try await launcher.previewSnapshot(id)
            }
        } catch {
            problem = launcher.snapshotMessage(error)
        }
    }
}
#endif

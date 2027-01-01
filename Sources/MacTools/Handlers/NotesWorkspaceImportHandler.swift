#if os(macOS)
import Combine
import Foundation
import MacToolsCore

@MainActor
final class NotesWorkspaceImportHandler: ObservableObject {
    private enum Source { case workspace(URL), markdown([URL]), markdownDirectory(URL) }

    @Published private(set) var preview: NotesWorkspaceImportStore.Preview?
    @Published private(set) var merge: NotesWorkspaceImportStore.MergePreview?
    @Published private(set) var recovery: NotesWorkspaceImportStore.RecoveryPreview?
    @Published private(set) var receipt: NotesWorkspaceImportStore.Receipt?
    @Published private(set) var feedback: String?
    @Published private(set) var working = false
    @Published private(set) var canPreviewAlternateMarkdown = false
    @Published private(set) var recentCopy: NotesWorkspaceImportStore.RecentCopy?
    @Published private(set) var revertedCopy: URL?
    private let store: NotesWorkspaceImportStore
    private let open: (URL) -> Void
    private var alternateMarkdownFolder: URL?

    init(store: NotesWorkspaceImportStore, open: @escaping (URL) -> Void) {
        self.store = store
        self.open = open
    }

    func inspect(_ directory: URL) { inspect(.workspace(directory)) }

    func refreshRecentCopy() async { recentCopy = try? await store.recentCopy() }

    func inspectMarkdown(_ files: [URL]) { if !files.isEmpty { inspect(.markdown(files)) } }

    func inspectAlternateMarkdown() {
        if let alternateMarkdownFolder { inspect(.markdownDirectory(alternateMarkdownFolder)) }
    }

    private func inspect(_ source: Source) {
        guard !working else { return }
        working = true
        preview = nil
        merge = nil
        recovery = nil
        receipt = nil
        feedback = nil
        alternateMarkdownFolder = nil
        canPreviewAlternateMarkdown = false
        Task { [weak self] in
            guard let self else { return }
            defer { self.working = false }
            do {
                switch source {
                case .workspace(let directory):
                    do {
                        self.preview = try await self.store.inspect(directory)
                    } catch NotesWorkspaceImportStore.Failure.missingIndex {
                        self.preview = try await self.store.inspectMarkdownDirectory(directory, fingerprint: MigrationSourceAdapter.fingerprint)
                    } catch NotesWorkspaceImportStore.Failure.incompatibleVersion(let version) {
                        self.alternateMarkdownFolder = directory.appendingPathComponent("notes", isDirectory: true)
                        self.canPreviewAlternateMarkdown = true
                        self.feedback = Self.message(for: NotesWorkspaceImportStore.Failure.incompatibleVersion(version))
                    }
                case .markdown(let files):
                    self.preview = try await self.store.inspectMarkdown(files, fingerprint: MigrationSourceAdapter.fingerprint)
                case .markdownDirectory(let directory):
                    self.preview = try await self.store.inspectMarkdownDirectory(directory, fingerprint: MigrationSourceAdapter.fingerprint)
                }
            } catch {
                self.feedback = Self.message(for: error)
            }
        }
    }

    func apply(_ destination: NotesWorkspaceImportStore.Destination) {
        guard !working, let preview else { return }
        working = true
        feedback = nil
        Task { [weak self] in
            guard let self else { return }
            defer { self.working = false }
            do {
                self.receipt = try await self.store.apply(preview.token, destination: destination)
                self.preview = nil
                self.merge = nil
                self.recovery = nil
                await self.refreshRecentCopy()
            } catch {
                self.feedback = Self.message(for: error)
            }
        }
    }

    func inspectRecovery(_ directory: URL) {
        guard !working, let preview else { return }
        working = true
        feedback = nil
        Task { [weak self] in
            guard let self else { return }
            defer { self.working = false }
            do {
                self.recovery = try await self.store.inspectRecovery(preview.token, from: directory)
                self.merge = nil
            } catch {
                self.feedback = localized("无法读取所选恢复目录。")
            }
        }
    }

    func previewMerge() {
        guard !working, let preview else { return }
        working = true
        feedback = nil
        merge = nil
        Task { [weak self] in
            guard let self else { return }
            defer { self.working = false }
            do { self.merge = try await self.store.previewMerge(preview.token) }
            catch { self.feedback = Self.message(for: error) }
        }
    }

    func applyMerge() {
        guard !working, let merge else { return }
        working = true
        feedback = nil
        Task { [weak self] in
            guard let self else { return }
            defer { self.working = false }
            do {
                self.receipt = try await self.store.applyMerge(merge.token)
                self.preview = nil
                self.merge = nil
                self.recovery = nil
                await self.refreshRecentCopy()
            } catch {
                self.merge = nil
                self.feedback = Self.message(for: error)
            }
        }
    }

    func undo(_ id: UUID) {
        guard !working else { return }
        working = true
        feedback = nil
        Task { [weak self] in
            guard let self else { return }
            defer { self.working = false }
            do {
                self.revertedCopy = try await self.store.undoCopy(id)
                if self.receipt?.id == id { self.receipt = nil }
                self.feedback = localized("已撤销导入，工作区复制件已移到恢复区。")
                await self.refreshRecentCopy()
            } catch {
                self.feedback = Self.message(for: error)
            }
        }
    }

    func cancelPreview() {
        guard !working else { return }
        working = true
        preview = nil
        merge = nil
        recovery = nil
        Task { [weak self] in
            guard let self else { return }
            await self.store.discard()
            self.working = false
        }
    }

    func openWorkspace() {
        if let receipt { open(receipt.directory) }
    }

    private static func message(for error: any Error) -> String {
        switch error {
        case NotesWorkspaceImportStore.Failure.missingIndex: localized("所选目录缺少工作区索引。")
        case NotesWorkspaceImportStore.Failure.incompatibleVersion(let version): localized("工作区版本 %@ 暂不可直接导入。", String(describing: version))
        case NotesWorkspaceImportStore.Failure.invalidIndex: localized("工作区索引损坏或含无效条目。")
        case NotesWorkspaceImportStore.Failure.noUsableNotes: localized("无法读取任何有效的便签正文。")
        case NotesWorkspaceImportStore.Failure.sourceChanged: localized("来源索引已发生变化，请重新预览。")
        case NotesWorkspaceImportStore.Failure.duplicateWorkspace: localized("这个工作区已存在。请重新预览并选择处理方式。")
        case NotesWorkspaceImportStore.Failure.conflictingAssets: localized("同名图片的内容不同，可分别保留为工作区副本。")
        case NotesWorkspaceImportStore.Failure.mergeLimit: localized("合并后超过工作区容量，可另建副本。")
        case NotesWorkspaceImportStore.Failure.activeWorkspace: localized("先切换到其他工作区，再撤销当前工作区的导入。")
        default: localized("无法核对或复制工作区，请检查目录访问和存储空间。")
        }
    }
}
#endif

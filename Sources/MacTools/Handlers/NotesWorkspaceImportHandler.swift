#if os(macOS)
import Combine
import Foundation
import MacToolsCore

@MainActor
final class NotesWorkspaceImportHandler: ObservableObject {
    @Published private(set) var preview: NotesWorkspaceImportStore.Preview?
    @Published private(set) var receipt: NotesWorkspaceImportStore.Receipt?
    @Published private(set) var feedback: String?
    @Published private(set) var working = false
    private let store: NotesWorkspaceImportStore
    private let open: (URL) -> Void

    init(store: NotesWorkspaceImportStore, open: @escaping (URL) -> Void) {
        self.store = store
        self.open = open
    }

    func inspect(_ directory: URL) {
        guard !working else { return }
        working = true
        preview = nil
        receipt = nil
        feedback = nil
        Task { [weak self] in
            guard let self else { return }
            defer { self.working = false }
            do { self.preview = try await self.store.inspect(directory) }
            catch { self.feedback = Self.message(for: error) }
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
            } catch {
                self.feedback = Self.message(for: error)
            }
        }
    }

    func cancelPreview() {
        guard !working else { return }
        working = true
        preview = nil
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
        case NotesWorkspaceImportStore.Failure.missingIndex: "所选目录缺少工作区索引。"
        case NotesWorkspaceImportStore.Failure.incompatibleVersion(let version): "工作区版本 \(version) 暂不可直接导入。"
        case NotesWorkspaceImportStore.Failure.invalidIndex: "工作区索引损坏或含无效条目。"
        case NotesWorkspaceImportStore.Failure.noUsableNotes: "无法读取任何有效的便签正文。"
        case NotesWorkspaceImportStore.Failure.sourceChanged: "来源索引已发生变化，请重新预览。"
        case NotesWorkspaceImportStore.Failure.duplicateWorkspace: "这个工作区已存在。请重新预览并选择处理方式。"
        default: "无法核对或复制工作区，请检查目录访问和存储空间。"
        }
    }
}
#endif

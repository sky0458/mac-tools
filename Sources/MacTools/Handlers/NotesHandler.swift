#if os(macOS)
import Foundation
import MacToolsCore

@MainActor
final class NotesHandler {
    private let store: NotesWorkspaceStore
    private(set) var workspace: NotesWorkspace?

    init(store: NotesWorkspaceStore) { self.store = store }

    func load() async throws -> NotesWorkspace {
        let loaded = try await store.load()
        workspace = loaded
        return loaded
    }

    func create(group: UUID? = nil) async throws -> NoteEditorHandler {
        guard let workspace else { throw NotesWorkspace.Failure.invalidWorkspace }
        let created = try await store.create(in: workspace.id, group: group)
        self.workspace = created.workspace
        return NoteEditorHandler(document: created.document, store: store)
    }

    func open(_ id: UUID) async throws -> NoteEditorHandler {
        guard let workspace else { throw NotesWorkspace.Failure.invalidWorkspace }
        return NoteEditorHandler(document: try await store.open(id, in: workspace.id), store: store)
    }

    func edit(_ edit: NotesWorkspace.Edit) async throws -> NotesWorkspace {
        guard let workspace else { throw NotesWorkspace.Failure.invalidWorkspace }
        let updated = try await store.edit(edit, in: workspace)
        self.workspace = updated
        return updated
    }

    func search(_ query: String, in scope: NotesWorkspace.Scope) -> [NotesWorkspace.Entry] {
        workspace?.search(query, in: scope) ?? []
    }

    func message(for error: any Error) -> String {
        switch error {
        case NotesWorkspace.Failure.tooManyNotes: "工作区已达到 512 张便签。"
        case NotesWorkspace.Failure.unknownNote: "便签已移除或无法读取。"
        case NotesWorkspace.Failure.workspaceChanged: "工作区已变化，请刷新。"
        case NotesWorkspace.Failure.unknownGroup: "分组已移除，请刷新。"
        case NotesWorkspace.Failure.invalidName: "请填写有效名称。"
        case NotesWorkspace.Failure.tooManyGroups: "工作区已达到 64 个分组。"
        case NotesWorkspace.Failure.invalidText: "便签正文需要使用 UTF-8。"
        case NotesWorkspace.Failure.textTooLarge, NotesWorkspaceRepository.Failure.sizeLimit: "便签文件超出大小限制。"
        default: "无法读取或保存便签工作区。"
        }
    }
}

@MainActor
final class NoteEditorHandler {
    enum Status {
        case saved, pending, saving, recoveryFound, copySaved
        case needsAttention(NotesWorkspaceStore.SaveResult.Issue, recovery: URL?)
    }

    private let store: NotesWorkspaceStore
    private let clock = ContinuousClock()
    private(set) var document: NoteDocument
    private(set) var status: Status
    private(set) var recovery: URL?
    private var text: String
    private var revision: UInt64 = 0
    private var savedRevision: UInt64 = 0
    private var protectedRevision: UInt64?
    private var firstPendingChange: ContinuousClock.Instant?
    private var lastChange: ContinuousClock.Instant?
    private var timer: Task<Void, Never>?
    private var saving: Task<Void, Never>?
    var onStatusChange: (() -> Void)?

    var needsFlush: Bool { revision != savedRevision && revision != protectedRevision }

    init(document: NoteDocument, store: NotesWorkspaceStore) {
        self.document = document
        self.store = store
        text = document.text
        recovery = document.recovery
        status = document.recovery == nil ? .saved : .recoveryFound
    }

    func replaceText(_ value: String) {
        text = value
        revision &+= 1
        let now = clock.now
        firstPendingChange = firstPendingChange ?? now
        lastChange = now
        if case .needsAttention = status { return }
        if saving == nil {
            report(.pending)
            schedule()
        }
    }

    func flush() async -> Bool {
        cancelTimer()
        if let saving { await saving.value }
        cancelTimer()
        if let next = beginSave() { await next.value }
        return !needsFlush
    }

    func export(to url: URL) async throws {
        let copy = text
        let version = revision
        try await store.export(copy, to: url)
        if revision == version {
            protectedRevision = version
            cancelTimer()
            report(.copySaved)
        }
    }

    private func schedule() {
        cancelTimer()
        guard let firstPendingChange, let lastChange else { return }
        let deadline = min(lastChange.advanced(by: .milliseconds(350)), firstPendingChange.advanced(by: .seconds(2)))
        timer = Task { [weak self, clock] in
            do {
                try await clock.sleep(until: deadline, tolerance: .milliseconds(10))
            } catch {
                return
            }
            guard let self, !Task.isCancelled else { return }
            self.timer = nil
            _ = self.beginSave()
        }
    }

    private func cancelTimer() {
        timer?.cancel()
        timer = nil
    }

    private func beginSave() -> Task<Void, Never>? {
        guard saving == nil, needsFlush else { return nil }
        let copy = text
        let version = revision
        let baseline = document
        firstPendingChange = nil
        report(.saving)
        saving = Task { [weak self, store] in
            let result = await store.save(baseline, text: copy)
            guard let self else { return }
            self.saving = nil
            switch result {
            case .saved(let committed):
                self.document = committed
                self.savedRevision = version
                if self.revision == version {
                    self.report(.saved)
                } else {
                    self.report(.pending)
                    self.schedule()
                }
            case .needsAttention(let issue, let url):
                if let url {
                    self.recovery = url
                    self.protectedRevision = version
                }
                self.report(.needsAttention(issue, recovery: url))
            }
        }
        return saving
    }

    private func report(_ value: Status) {
        status = value
        onStatusChange?()
    }
}
#endif

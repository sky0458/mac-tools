#if os(macOS)
import Combine
import Foundation
import MacToolsCore

@MainActor
final class NotesHandler: ObservableObject {
    enum WorkspaceChoice: Sendable {
        case builtIn
        case open(URL)
        case create(URL, name: String)
        case relocate(URL, expected: UUID)
    }

    private let workspaces: NotesWorkspaces
    private let preferences: ModulePreferences
    private var store: NotesWorkspaceStore?
    private var notePlacements: [UUID: NoteWindowPlacement] = [:]
    private var pendingPlacements: [UUID: [UUID: NoteWindowPlacement]] = [:]
    private var placementTimer: Task<Void, Never>?
    private var placementWrite: Task<Void, Never>?
    private(set) var workspace: NotesWorkspace?
    private(set) var reference: NotesWorkspaces.Reference?
    @Published private(set) var enabled = false
    @Published private(set) var changingAvailability = false
    @Published private(set) var availabilityProblem: String?

    init(workspaces: NotesWorkspaces, preferences: ModulePreferences) {
        self.workspaces = workspaces
        self.preferences = preferences
    }

    func loadAvailability() {
        do {
            enabled = try preferences.notesEnabled(previouslyUsed: workspaces.hasPreviousWorkspace)
        } catch {
            availabilityProblem = localized("无法读取便签设置。")
        }
    }

    func changeAvailability(to enabled: Bool, prepareToDisable: () async -> Bool) async -> Bool {
        guard !changingAvailability else { return false }
        guard enabled != self.enabled else { return true }
        changingAvailability = true
        availabilityProblem = nil
        defer { changingAvailability = false }
        if !enabled, !(await prepareToDisable()) {
            availabilityProblem = localized("便签仍在处理或有未保存内容，请回到便签窗口处理后重试。")
            return false
        }
        do {
            try preferences.setNotesEnabled(enabled)
            self.enabled = enabled
            return true
        } catch {
            availabilityProblem = localized("无法保存便签开关。")
            return false
        }
    }

    func flushPlacements() async -> Bool {
        await finishPlacementWrites()?.value
        return pendingPlacements.isEmpty
    }

    func releaseWorkspace() {
        workspace = nil
        reference = nil
        store = nil
        notePlacements.removeAll()
    }

    func load() async throws -> NotesWorkspace {
        if let store {
            let loaded = try await store.load(createIfMissing: false)
            workspace = loaded
            return loaded
        }
        reference = try await workspaces.preferred()
        if let reference {
            let directory = await Task.detached { NotesDirectoryAdapter.resolve(reference) }.value
            return try await select(.relocate(directory, expected: reference.id))
        }
        return try await select(.builtIn)
    }

    func select(_ choice: WorkspaceChoice) async throws -> NotesWorkspace {
        if let saving = finishPlacementWrites() { await saving.value }
        let destination = await Task.detached { () -> NotesWorkspaces.Destination in
            switch choice {
            case .builtIn:
                return NotesWorkspaces.Destination.builtIn
            case .open(let directory):
                return .existing(directory, bookmark: NotesDirectoryAdapter.bookmark(for: directory))
            case .create(let directory, let name):
                return .create(directory, name: name, bookmark: NotesDirectoryAdapter.bookmark(for: directory))
            case .relocate(let directory, let id):
                return .relocate(directory, expected: id, bookmark: NotesDirectoryAdapter.bookmark(for: directory))
            }
        }.value
        let opened = try await workspaces.choose(destination)
        let existing = (try? await workspaces.placements(in: opened.workspace.id)) ?? [:]
        notePlacements = existing.merging(pendingPlacements[opened.workspace.id] ?? [:]) { _, pending in pending }
        workspace = opened.workspace
        store = opened.store
        reference = opened.reference
        return opened.workspace
    }

    func placement(for id: UUID) -> NoteWindowPlacement? { notePlacements[id] }

    func remember(_ placement: NoteWindowPlacement, for id: UUID, in workspaceID: UUID) {
        guard placement.isValid else { return }
        if workspace?.id == workspaceID {
            guard notePlacements[id] != placement else { return }
            notePlacements[id] = placement
        }
        pendingPlacements[workspaceID, default: [:]][id] = placement
        schedulePlacementWrite()
    }

    func finishPlacementWrites() -> Task<Void, Never>? {
        placementTimer?.cancel()
        placementTimer = nil
        guard let current = placementWrite else { return writePlacements() }
        return Task { [weak self] in
            await current.value
            guard let self else { return }
            self.placementTimer?.cancel()
            self.placementTimer = nil
            await self.writePlacements()?.value
        }
    }

    private func schedulePlacementWrite() {
        guard !pendingPlacements.isEmpty, placementTimer == nil, placementWrite == nil else { return }
        placementTimer = Task { [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(350))
            } catch {
                return
            }
            guard let self, !Task.isCancelled else { return }
            self.placementTimer = nil
            _ = self.writePlacements()
        }
    }

    private func writePlacements() -> Task<Void, Never>? {
        guard !pendingPlacements.isEmpty, placementWrite == nil else { return nil }
        let changes = pendingPlacements
        pendingPlacements.removeAll(keepingCapacity: true)
        placementWrite = Task { [weak self, workspaces] in
            do {
                try await workspaces.savePlacements(changes)
                self?.placementWrite = nil
                self?.schedulePlacementWrite()
            } catch {
                guard let self else { return }
                self.placementWrite = nil
                self.pendingPlacements.merge(changes) { newer, earlier in newer.merging(earlier) { current, _ in current } }
            }
        }
        return placementWrite
    }

    func create(group: UUID? = nil) async throws -> NoteEditorHandler {
        guard let workspace, let store else { throw NotesWorkspace.Failure.invalidWorkspace }
        let created = try await store.create(in: workspace.id, group: group)
        self.workspace = created.workspace
        return NoteEditorHandler(document: created.document, store: store)
    }

    func open(_ id: UUID) async throws -> NoteEditorHandler {
        guard let workspace, let store else { throw NotesWorkspace.Failure.invalidWorkspace }
        return NoteEditorHandler(document: try await store.open(id, in: workspace.id), store: store)
    }

    func openRemembered(excluding opened: Set<UUID>, limit: Int) async throws -> (editors: [NoteEditorHandler], unavailable: Int, deferred: Int) {
        guard let workspace, let store else { throw NotesWorkspace.Failure.invalidWorkspace }
        let result = try await store.rememberedPapers(in: workspace.id, excluding: opened, limit: limit)
        let editors = result.documents.map { NoteEditorHandler(document: $0, store: store) }
        return (editors, result.unavailableCount, result.deferredCount)
    }

    func edit(_ edit: NotesWorkspace.Edit) async throws -> NotesWorkspace {
        guard let workspace, let store else { throw NotesWorkspace.Failure.invalidWorkspace }
        let updated = try await store.edit(edit, in: workspace)
        self.workspace = updated
        return updated
    }

    func backup(to directory: URL) async throws -> URL {
        guard let workspace, let store else { throw NotesWorkspace.Failure.invalidWorkspace }
        return try await store.backup(workspace.id, to: directory)
    }

    func search(_ query: String, in scope: NotesWorkspace.Scope) -> [NotesWorkspace.Entry] {
        workspace?.search(query, in: scope) ?? []
    }

    func message(for error: any Error) -> String {
        switch error {
        case NotesWorkspace.Failure.tooManyNotes: localized("工作区已达到 512 张便签。")
        case NotesWorkspace.Failure.unknownNote: localized("便签已移除或无法读取。")
        case NotesWorkspace.Failure.workspaceChanged: localized("工作区已变化，请刷新。")
        case NotesWorkspace.Failure.unknownGroup: localized("分组已移除，请刷新。")
        case NotesWorkspace.Failure.invalidName: localized("请填写有效名称。")
        case NotesWorkspace.Failure.tooManyGroups: localized("工作区已达到 64 个分组。")
        case NotesWorkspace.Failure.directoryNotEmpty: localized("请为新工作区选择空文件夹。")
        case NotesWorkspace.Failure.missingIndex: localized("所选目录缺少工作区索引。")
        case NotesWorkspace.Failure.wrongWorkspace: localized("所选目录属于另一个工作区。")
        case NotesWorkspace.Failure.backupDestination: localized("请选择工作区以外的备份目录。")
        case NotesWorkspace.Failure.invalidText: localized("便签正文需要使用 UTF-8。")
        case NotesWorkspace.Failure.textTooLarge, NotesWorkspaceRepository.Failure.sizeLimit: localized("便签文件超出大小限制。")
        default: localized("无法读取或保存便签工作区。")
        }
    }
}

@MainActor
final class NoteEditorHandler {
    private static let images = NoteImageAdapter()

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

    func attach(_ input: NoteImageAdapter.Input) async throws -> NoteAttachment {
        let baseline = document
        let image = try await Self.images.prepare(input)
        try Task.checkCancellation()
        return try await store.attach(image, to: baseline)
    }

    func thumbnail(for reference: NoteAssetReference) async -> Data? {
        try? await Self.images.thumbnail(reference, workspace: document.workspaceID, note: document.id, store: store)
    }

    func recoveryComparison() async throws -> (stored: String, draft: String, location: URL)? {
        try await store.recoveryComparison(for: document)
    }

    func attachmentMessage(_ error: any Error) -> String {
        switch error {
        case NoteImage.Failure.limits, NotesWorkspaceRepository.Failure.sizeLimit:
            return localized("图片超过 16 MiB、8,192 像素长边或 1,200 万像素限制。")
        case NoteImage.Failure.unsupported:
            return localized("请选择可读取的 PNG 或 JPEG 图片。")
        case NoteImage.Failure.assetConflict:
            return localized("相同标识的附件已存在且内容有差异。")
        default:
            return localized("无法保存图片附件。")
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

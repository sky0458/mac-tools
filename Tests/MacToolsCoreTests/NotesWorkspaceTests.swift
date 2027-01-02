import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import MacToolsCore
import Testing

struct NotesWorkspaceTests {
    @Test func createsAndReopensNotesWithExactUnicodeAndLineEndingBytes() async throws {
        let location = makeLocation()
        defer { try? FileManager.default.removeItem(at: location.base) }
        let store = NotesWorkspaceStore(repository: location.repository)
        let workspace = try await store.load()
        let created = try await store.create(in: workspace.id)
        let id = created.document.id
        let original = "# 记录\r\n日本語 e\u{0301} 👩🏻‍💻\r\n- [ ] 检查\r\n"
        guard case .saved(let first) = await store.save(created.document, text: original) else {
            Issue.record("Expected the initial Markdown commit to succeed")
            return
        }
        let modified = original + "\r\n新行"
        guard case .saved = await store.save(first, text: modified) else {
            Issue.record("Expected the edited Markdown commit to succeed")
            return
        }

        let reopened = NotesWorkspaceStore(repository: location.repository)
        #expect(try await reopened.load().entries.map(\.id) == [id])
        #expect(try await reopened.open(id, in: workspace.id).contents == Data(modified.utf8))
        #expect(try Data(contentsOf: body(location.root, id: id)) == Data(modified.utf8))
        let previous = location.root.appendingPathComponent(".recovery/\(id.uuidString.lowercased()).previous.md")
        #expect(try Data(contentsOf: previous) == Data(original.utf8))
    }

    @Test func keepsAnExternalEditAndPersistsACopyOfTheLocalDraft() async throws {
        let location = makeLocation()
        defer { try? FileManager.default.removeItem(at: location.base) }
        let store = NotesWorkspaceStore(repository: location.repository)
        let workspace = try await store.load()
        let note = try await store.create(in: workspace.id).document
        let destination = body(location.root, id: note.id)
        let external = Data("外部修改\r\n".utf8)
        try external.write(to: destination, options: .atomic)

        let text = "未提交的本地稿 🙂"
        guard case .needsAttention(.externalChange, recovery: let draft?) = await store.save(note, text: text) else {
            Issue.record("Expected a persisted recovery draft")
            return
        }
        #expect(try Data(contentsOf: draft) == Data(text.utf8))
        #expect(try Data(contentsOf: destination) == external)

        let restarted = NotesWorkspaceStore(repository: location.repository)
        let reopened = try await restarted.open(note.id, in: workspace.id)
        #expect(reopened.contents == external)
        #expect(reopened.recovery?.standardizedFileURL == draft.standardizedFileURL)
    }

    @Test func canExportUnsavedTextWhenTheWorkspaceAndRecoveryCannotAcceptIt() async throws {
        let location = makeLocation()
        defer { try? FileManager.default.removeItem(at: location.base) }
        let store = NotesWorkspaceStore(repository: location.repository)
        let workspace = try await store.load()
        let note = try await store.create(in: workspace.id).document
        let destination = body(location.root, id: note.id)
        let disk = Data("保留".utf8)
        try disk.write(to: destination, options: .atomic)
        try Data("occupied".utf8).write(to: location.base.appendingPathComponent("Recovery"))
        let local = "可另存的稿件"

        guard case .needsAttention(.externalChange, recovery: nil) = await store.save(note, text: local) else {
            Issue.record("Expected no recovery URL when its directory could not be created")
            return
        }
        let exported = location.base.appendingPathComponent("Copied Markdown.md")
        try await store.export(local, to: exported)
        #expect(try Data(contentsOf: exported) == Data(local.utf8))
        #expect(try Data(contentsOf: destination) == disk)
    }

    @Test func rejectsOversizedTextAndRefusesToFollowASymlinkedNote() async throws {
        let location = makeLocation()
        defer { try? FileManager.default.removeItem(at: location.base) }
        let store = NotesWorkspaceStore(repository: location.repository)
        let workspace = try await store.load()
        let note = try await store.create(in: workspace.id).document
        let path = body(location.root, id: note.id)
        let large = String(repeating: "A", count: NotesWorkspace.maximumTextBytes + 1)
        guard case .needsAttention(.tooLarge, recovery: nil) = await store.save(note, text: large) else {
            Issue.record("Expected the editor to retain an oversized draft in memory")
            return
        }
        #expect(try Data(contentsOf: path).isEmpty)
        let outside = location.base.appendingPathComponent("outside.md")
        let external = Data("外部文件".utf8)
        try external.write(to: outside)
        try FileManager.default.removeItem(at: path)
        try FileManager.default.createSymbolicLink(at: path, withDestinationURL: outside)

        await #expect(throws: NotesWorkspaceRepository.Failure.unsafeFile) { try await store.open(note.id, in: workspace.id) }
        guard case .needsAttention(.unavailable, recovery: let draft?) = await store.save(note, text: "本地稿") else {
            Issue.record("Expected the symlink to block writes and leave a recovery draft")
            return
        }
        #expect(try Data(contentsOf: outside) == external)
        #expect(try Data(contentsOf: draft) == Data("本地稿".utf8))
    }

    @Test func groupsFindsTrashesAndRestoresNotesWithTheirOriginalBytes() async throws {
        let location = makeLocation()
        defer { try? FileManager.default.removeItem(at: location.base) }
        let store = NotesWorkspaceStore(repository: location.repository)
        let original = try await store.load()
        let work = UUID()
        let home = UUID()
        let first = try await store.edit(.addGroup(id: work, name: " 工作 "), in: original)
        let grouped = try await store.edit(.addGroup(id: home, name: "生活"), in: first)
        #expect(grouped.orderedGroups.map(\.name).contains("工作"))
        let note = try await store.create(in: original.id, group: work)
        let id = note.document.id
        let text = "## 会议\r\n确定范围"
        guard case .saved = await store.save(note.document, text: text) else {
            Issue.record("Expected the note body to be committed")
            return
        }
        let titled = try await store.edit(.renameNote(id: id, title: "  Café 会议  "), in: note.workspace)
        #expect(titled.search("cafe 会议", in: .group(work)).map(\.id) == [id])
        let moved = try await store.edit(.moveNote(id: id, group: home), in: titled)
        #expect(moved.search("", in: .group(work)).isEmpty)
        #expect(moved.search("会议", in: .group(home)).map(\.id) == [id])

        let trashed = try await store.edit(.setTrashed(id: id, trashed: true), in: moved)
        #expect(trashed.search("会议").isEmpty)
        #expect(trashed.search("会议", in: .trash).map(\.id) == [id])
        await #expect(throws: NotesWorkspace.Failure.unknownNote) { try await store.open(id, in: original.id) }
        #expect(try Data(contentsOf: body(location.root, id: id)) == Data(text.utf8))

        let restored = try await store.edit(.setTrashed(id: id, trashed: false), in: trashed)
        #expect(restored.search("", in: .group(home)).map(\.id) == [id])
        let detached = try await store.edit(.removeGroup(home), in: restored)
        #expect(detached.search("").first?.metadata.group == nil)
        #expect(try await store.open(id, in: original.id).contents == Data(text.utf8))
    }

    @Test func requiresManagementEditsToUseTheCatalogTheUserSaw() async throws {
        let location = makeLocation()
        defer { try? FileManager.default.removeItem(at: location.base) }
        let first = NotesWorkspaceStore(repository: location.repository)
        let second = NotesWorkspaceStore(repository: location.repository)
        let original = try await first.load()
        let updated = try await second.edit(.addGroup(id: UUID(), name: "外部更新"), in: original)

        await #expect(throws: NotesWorkspace.Failure.workspaceChanged) {
            try await first.edit(.addGroup(id: UUID(), name: "过期编辑"), in: original)
        }
        #expect(try await first.load() == updated)
    }

    @Test func restoresTheVisibleSessionWhileKeepingAnIndividuallyClosedPaperOut() {
        var session = NotesWindowSession()
        let papers = (0..<12).map { _ in UUID() }
        for paper in papers {
            let opened = session.open(paper)
            #expect(opened)
        }
        let duplicate = session.open(papers[0])
        let overflow = session.open(UUID())
        #expect(duplicate)
        #expect(!overflow)
        session.setPresented(true)
        #expect(session.visibleNotes == papers)

        session.setPresented(false)
        #expect(session.visibleNotes.isEmpty)
        #expect(session.openNotes == papers)
        session.close(papers[3])
        session.setPresented(true)

        #expect(session.visibleNotes == papers.filter { $0 != papers[3] })
        #expect(session.canOpenAnother)
    }

    @Test func storesPaperAndPinWithWorkspaceMetadataAndKeepsTheMarkdownUntouched() async throws {
        let location = makeLocation()
        defer { try? FileManager.default.removeItem(at: location.base) }
        let store = NotesWorkspaceStore(repository: location.repository)
        let workspace = try await store.load()
        let added = try await store.create(in: workspace.id)
        #expect(added.document.metadata.pinned)
        let text = "纸窗\r\n"
        guard case .saved = await store.save(added.document, text: text) else {
            Issue.record("Expected the initial body to be saved")
            return
        }
        let unpinned = try await store.edit(.setPinned(id: added.document.id, pinned: false), in: added.workspace)
        _ = try await store.edit(.setPaper(id: added.document.id, paper: .rose), in: unpinned)
        let reopened = try await NotesWorkspaceStore(repository: location.repository)
            .open(added.document.id, in: workspace.id)
        #expect(!reopened.metadata.pinned)
        #expect(reopened.metadata.paper == .rose)
        #expect(reopened.contents == Data(text.utf8))
    }

    @Test func defaultsToShiftF1AndPersistsExplicitOptOutIndependently() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let repository = SettingsRepository(file: root.appendingPathComponent("settings.json"))
        let preferences = ShortcutPreferences(repository: repository)
        let launch = Shortcut(keyCode: 13, keyLabel: "W", modifiers: [.option, .command])
        try preferences.set(launch, for: .launcher)
        #expect(try preferences.chosen(for: .notes) == Shortcut(keyCode: 122, keyLabel: "F1", modifiers: .shift))
        try preferences.set(nil, for: .notes)
        #expect(try preferences.chosen(for: .notes) == nil)
        #expect(try preferences.chosen(for: .launcher) == launch)
    }

    @Test func prefersTheChosenWorkspaceAndRelocatesOnlyTheSameWorkspaceIdentity() async throws {
        let location = makeLocation()
        defer { try? FileManager.default.removeItem(at: location.base) }
        let base = location.base.appendingPathComponent("App", isDirectory: true)
        let workspaces = NotesWorkspaces(base: base)
        let builtIn = try await workspaces.choose(.builtIn)
        let external = location.base.appendingPathComponent("Visible", isDirectory: true)
        try FileManager.default.createDirectory(at: external, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o755])
        let created = try await workspaces.choose(.create(external, name: "项目笔记", bookmark: nil))
        #expect(created.workspace.id != builtIn.workspace.id)
        #expect(try await workspaces.preferred()?.id == created.workspace.id)
        let document = try await created.store.create(in: created.workspace.id).document
        let moved = location.base.appendingPathComponent("Moved", isDirectory: true)
        try FileManager.default.moveItem(at: external, to: moved)

        await #expect(throws: NotesWorkspace.Failure.wrongWorkspace) {
            try await workspaces.choose(.relocate(base.appendingPathComponent("Workspace"),
                                                  expected: created.workspace.id, bookmark: nil))
        }
        #expect(try await workspaces.preferred()?.directory == external)
        let resolved = try await workspaces.choose(.relocate(moved, expected: created.workspace.id, bookmark: nil))
        #expect(resolved.workspace.id == created.workspace.id)
        #expect(try await workspaces.preferred()?.directory == moved)
        #expect(try await resolved.store.open(document.id, in: resolved.workspace.id).contents.isEmpty)

        guard case .needsAttention(.unavailable, recovery: let draft?) = await created.store.save(document, text: "原窗口的修改")
        else {
            Issue.record("Expected the editor to keep a draft when its workspace moved")
            return
        }
        #expect(!FileManager.default.fileExists(atPath: external.path))
        #expect(try Data(contentsOf: draft) == Data("原窗口的修改".utf8))
        let switchedBack = try await workspaces.choose(.builtIn)
        #expect(switchedBack.workspace.id == builtIn.workspace.id)
        #expect(try await workspaces.preferred() == nil)
    }

    @Test func neitherOpeningNorInitializingAnUnsuitableFolderAltersItsContents() async throws {
        let location = makeLocation()
        defer { try? FileManager.default.removeItem(at: location.base) }
        let workspaces = NotesWorkspaces(base: location.base.appendingPathComponent("App"))
        let external = location.base.appendingPathComponent("Existing User Folder", isDirectory: true)
        try FileManager.default.createDirectory(at: external, withIntermediateDirectories: true)
        let file = external.appendingPathComponent("keep.md")
        let bytes = Data("原有文件".utf8)
        try bytes.write(to: file)

        await #expect(throws: NotesWorkspace.Failure.missingIndex) {
            try await workspaces.choose(.existing(external, bookmark: nil))
        }
        await #expect(throws: NotesWorkspace.Failure.directoryNotEmpty) {
            try await workspaces.choose(.create(external, name: "空工作区", bookmark: nil))
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: external.path) == ["keep.md"])
        #expect(try Data(contentsOf: file) == bytes)
        #expect(try await workspaces.preferred() == nil)
    }

    @Test func producesAReopenableWorkspaceBackupWithExactDocumentsAndAssets() async throws {
        let location = makeLocation()
        defer { try? FileManager.default.removeItem(at: location.base) }
        let store = NotesWorkspaceStore(repository: location.repository)
        let workspace = try await store.load()
        let note = try await store.create(in: workspace.id).document
        let text = "# 原文\r\n![图片](../assets/shared.png)\r\n"
        guard case .saved(let saved) = await store.save(note, text: text) else {
            Issue.record("Expected the fixture Markdown to be committed")
            return
        }
        guard case .saved = await store.save(saved, text: text + "\r\n完成") else {
            Issue.record("Expected the previous Markdown to be available in recovery")
            return
        }
        let asset = Data([137, 80, 78, 71])
        try asset.write(to: location.root.appendingPathComponent("assets/shared.png"))
        let parent = location.base.appendingPathComponent("Backups", isDirectory: true)
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)

        let copy = try await store.backup(workspace.id, to: parent)
        let restored = NotesWorkspaceStore(repository: NotesWorkspaceRepository(
            root: copy, recoveryRoot: location.base.appendingPathComponent("Recovery")
        ))
        #expect(try await restored.load(createIfMissing: false).id == workspace.id)
        #expect(try await restored.open(note.id, in: workspace.id).contents == Data((text + "\r\n完成").utf8))
        #expect(try Data(contentsOf: copy.appendingPathComponent("assets/shared.png")) == asset)
        let previous = ".recovery/\(note.id.uuidString.lowercased()).previous.md"
        #expect(try Data(contentsOf: copy.appendingPathComponent(previous)) == Data(text.utf8))
        #expect(!FileManager.default.fileExists(atPath: copy.appendingPathComponent("workspace.lock").path))
    }

    @Test func abandonsAnIncompleteBackupAndRefusesAWorkspaceSubdirectoryDestination() async throws {
        let location = makeLocation()
        defer { try? FileManager.default.removeItem(at: location.base) }
        let store = NotesWorkspaceStore(repository: location.repository)
        let workspace = try await store.load()
        let note = try await store.create(in: workspace.id).document
        let parent = location.base.appendingPathComponent("Backups", isDirectory: true)
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        await #expect(throws: NotesWorkspace.Failure.backupDestination) {
            try await store.backup(workspace.id, to: location.root.appendingPathComponent("assets"))
        }

        let outside = location.base.appendingPathComponent("outside.png")
        let outsideBytes = Data([137, 80, 78, 71])
        try outsideBytes.write(to: outside)
        let unsafe = location.root.appendingPathComponent("assets/unsafe.png")
        try FileManager.default.createSymbolicLink(at: unsafe, withDestinationURL: outside)
        await #expect(throws: NotesWorkspaceRepository.Failure.unsafeFile) {
            try await store.backup(workspace.id, to: parent)
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: parent.path).isEmpty)
        #expect(try Data(contentsOf: outside) == outsideBytes)
        #expect(try await store.open(note.id, in: workspace.id).contents.isEmpty)
    }

    @Test func fitsTheLastPaperPlacementOnAnAvailableSmallerDisplay() {
        let external = CGRect(x: -1440, y: 24, width: 1440, height: 936)
        let original = CGRect(x: -400, y: 40, width: 350, height: 300)
        let placement = NoteWindowPlacement(displayID: "External", frame: original, visibleBounds: external)
        let minimum = CGSize(width: 290, height: 170)
        let laptop = CGRect(x: 0, y: 28, width: 800, height: 590)

        #expect(placement.frame(in: laptop, minimumSize: minimum) == CGRect(x: 450, y: 28, width: 350, height: 300))
        #expect(placement.frame(in: external, minimumSize: minimum) == original)
    }

    @Test func storesPositionsByWorkspaceWithoutChangingTheWorkspaceChoiceOrBody() async throws {
        let location = makeLocation()
        defer { try? FileManager.default.removeItem(at: location.base) }
        let base = location.base.appendingPathComponent("App")
        let workspaces = NotesWorkspaces(base: base)
        let external = location.base.appendingPathComponent("Project", isDirectory: true)
        try FileManager.default.createDirectory(at: external, withIntermediateDirectories: true)
        let selected = try await workspaces.choose(.create(external, name: "项目", bookmark: nil))
        let note = try await selected.store.create(in: selected.workspace.id).document
        let screen = CGRect(x: 0, y: 25, width: 1440, height: 875)
        let frame = CGRect(x: 940, y: 200, width: 370, height: 318)
        let placement = NoteWindowPlacement(displayID: "Primary", frame: frame, visibleBounds: screen)

        try await workspaces.savePlacements([selected.workspace.id: [note.id: placement]])
        let reopened = NotesWorkspaces(base: base)
        #expect(try await reopened.placements(in: selected.workspace.id)[note.id] == placement)
        #expect(try await reopened.placements(in: UUID()).isEmpty)
        #expect(try await reopened.preferred()?.id == selected.workspace.id)
        #expect(try await selected.store.open(note.id, in: selected.workspace.id).contents.isEmpty)
    }

    @Test func commitsAndReusesAnAttachmentBeforeAnyMarkdownReferenceIsWritten() async throws {
        let location = makeLocation()
        defer { try? FileManager.default.removeItem(at: location.base) }
        let store = NotesWorkspaceStore(repository: location.repository)
        let workspace = try await store.load()
        let note = try await store.create(in: workspace.id).document
        let bytes = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 1])
        let digest = String(repeating: "a", count: 64)
        let image = try NoteImage(bytes: bytes, format: .png, width: 1, height: 1, contentID: digest)

        let first = try await store.attach(image, to: note)
        let second = try await store.attach(image, to: note)
        let assets = location.root.appendingPathComponent("assets")
        #expect(first == second)
        #expect(try FileManager.default.contentsOfDirectory(atPath: assets.path) == [first.fileName])
        #expect(try Data(contentsOf: body(location.root, id: note.id)) == note.contents)
        #expect(try Data(contentsOf: assets.appendingPathComponent(first.fileName)) == bytes)
        let reference = try #require(NoteAssetReference(markdownPath: "../assets/\(first.fileName)"))
        #expect(try await store.image(reference, workspace: workspace.id, note: note.id) == bytes)

        let conflicting = try NoteImage(bytes: bytes + Data([2]), format: .png, width: 1, height: 1, contentID: digest)
        await #expect(throws: NoteImage.Failure.assetConflict) { try await store.attach(conflicting, to: note) }
        #expect(try Data(contentsOf: assets.appendingPathComponent(first.fileName)) == bytes)

        guard case .saved(let saved) = await store.save(note, text: first.markdown) else {
            Issue.record("Expected the reference to the verified attachment to save")
            return
        }
        #expect(saved.text == "![图片](../assets/\(digest).png)")
    }

    @Test func neverResolvesASymlinkedAttachmentAndReportsMissingImages() async throws {
        let location = makeLocation()
        defer { try? FileManager.default.removeItem(at: location.base) }
        let store = NotesWorkspaceStore(repository: location.repository)
        let workspace = try await store.load()
        let note = try await store.create(in: workspace.id).document
        let reference = try #require(NoteAssetReference(markdownPath: "../assets/sample.png"))
        #expect(try await store.image(reference, workspace: workspace.id, note: note.id) == nil)
        let outside = location.base.appendingPathComponent("outside.png")
        try Data([0x89, 0x50, 0x4e, 0x47]).write(to: outside)
        try FileManager.default.createSymbolicLink(at: location.root.appendingPathComponent("assets/sample.png"),
                                                   withDestinationURL: outside)
        await #expect(throws: NotesWorkspaceRepository.Failure.unsafeFile) {
            try await store.image(reference, workspace: workspace.id, note: note.id)
        }
    }

    @Test func rejectsOversizedDimensionsInvalidNamesAndMismatchedImageHeaders() throws {
        let signature = Data([0xFF, 0xD8, 0xFF])
        let digest = String(repeating: "0", count: 64)
        #expect(throws: NoteImage.Failure.limits) {
            try NoteImage(bytes: signature, format: .jpeg, width: 8192, height: 8192, contentID: digest)
        }
        #expect(throws: NoteImage.Failure.invalidIdentifier) {
            try NoteImage(bytes: signature, format: .jpeg, width: 20, height: 20, contentID: "../outside")
        }
        #expect(throws: NoteImage.Failure.unsupported) {
            try NoteImage(bytes: signature, format: .png, width: 20, height: 20, contentID: digest)
        }
    }

    @Test func decodesPortableWorkspaceDefaultsAndKeepsTheNoteMetadata() throws {
        let bytes = Data(#"""
        {
          "version":1,
          "id":"7b4d5536-3768-4c35-986b-1ecc13e96b24",
          "name":"导入样例",
          "groups":{"bea57c22-29b1-4627-97d0-477ef7065649":"工作"},
          "notes":{
            "4d08e46f-69ed-4e9e-b28f-e2fa4554dae0":{
              "summary":"旧稿",
              "group":"bea57c22-29b1-4627-97d0-477ef7065649",
              "pinned":true,
              "image_sizes":{"../assets/test.png#1":"compact"}
            }
          }
        }
        """#.utf8)
        let workspace = try JSONDecoder().decode(NotesWorkspace.self, from: bytes)
        try workspace.validate()
        let note = try #require(workspace.entries.first)
        #expect(note.metadata.name == "旧稿")
        #expect(note.metadata.pinned)
        #expect(note.metadata.paper == .yellow)
        #expect(note.metadata.imageSizes["../assets/test.png#1"] == .compact)
        let reencoded = try JSONEncoder().encode(workspace)
        #expect(try JSONDecoder().decode(NotesWorkspace.self, from: reencoded) == workspace)
    }

    private func makeLocation() -> (base: URL, root: URL, repository: NotesWorkspaceRepository) {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let root = base.appendingPathComponent("Workspace")
        return (base, root, NotesWorkspaceRepository(root: root, recoveryRoot: base.appendingPathComponent("Recovery")))
    }

    private func body(_ root: URL, id: UUID) -> URL {
        root.appendingPathComponent("notes/\(id.uuidString.lowercased()).md")
    }
}

import Foundation
import MacToolsCore
import Testing

struct LauncherSnapshotTests {
    @Test func capturesTheLibraryBeforeTheFirstChangeOfEachDayAndSkipsNoOpEdits() async throws {
        let location = makeLocation()
        defer { try? FileManager.default.removeItem(at: location.directory) }
        let store = location.store
        let date = Date(timeIntervalSince1970: 1_750_000_000)
        _ = try await store.edit(.reorderGroup(id: "favorites", by: 0), at: date)
        #expect(try await store.snapshots().snapshots.isEmpty)

        _ = try await store.edit(.addGroup(id: "work", name: "工作"), at: date)
        let last = try await store.edit(.addGroup(id: "home", name: "生活"), at: date.addingTimeInterval(10))
        let dayOne = try await store.snapshots()
        let first = try #require(dayOne.snapshots.first)
        #expect(dayOne.snapshots.count == 1)
        #expect(first.kind == .daily)
        #expect(first.groupCount == 1)

        _ = try await store.edit(.removeGroup("home"), at: date.addingTimeInterval(86_400))
        let dayTwo = try await store.snapshots()
        let second = try #require(dayTwo.snapshots.first)
        #expect(dayTwo.snapshots.count == 2)
        #expect(second.groupCount == last.groups.count)
    }

    @Test func previewDescribesChangesAndRestoreSavesThePreviousState() async throws {
        let location = makeLocation()
        defer { try? FileManager.default.removeItem(at: location.directory) }
        let store = location.store
        let date = Date(timeIntervalSince1970: 1_750_000_000)
        let listing = try await store.createSnapshot(at: date)
        let initial = try #require(listing.snapshots.first)
        let replaced = try await store.edit(.removeItem("com.apple.calculator"), at: date.addingTimeInterval(1))
        let preview = try await store.previewRestore(id: initial.id)

        #expect(preview.hasChanges)
        #expect(preview.addedItems == 1)
        #expect(preview.removedItems == 0)
        #expect(preview.changesGroupLayout)
        let restored = try await store.restore(preview, at: date.addingTimeInterval(2))
        #expect(restored == .initial)
        #expect(try location.repository.read() == restored)

        let snapshots = try await store.snapshots()
        let beforeRestore = try #require(snapshots.snapshots.first { $0.kind == .beforeRestore })
        #expect(beforeRestore.itemCount == 2)
        let rollback = try await store.previewRestore(id: beforeRestore.id)
        #expect(try await store.restore(rollback, at: date.addingTimeInterval(3)) == replaced)
    }

    @Test func retainsNewestSevenValidSnapshotsAndLeavesCorruptDataAvailable() async throws {
        let location = makeLocation()
        defer { try? FileManager.default.removeItem(at: location.directory) }
        let store = location.store
        let date = Date(timeIntervalSince1970: 1_750_000_000)
        let first = try await store.createSnapshot(at: date)
        let firstID = try #require(first.snapshots.first?.id)
        let corrupt = location.directory.appendingPathComponent("Snapshots/manual-corrupt.json")
        let bytes = Data("truncated".utf8)
        try bytes.write(to: corrupt)
        for offset in 1...9 {
            _ = try await store.createSnapshot(at: date.addingTimeInterval(Double(offset)))
        }

        let listing = try await store.snapshots()
        #expect(listing.snapshots.count == 7)
        #expect(listing.unreadableCount == 1)
        #expect(listing.snapshots.first?.date == date.addingTimeInterval(9))
        #expect(listing.snapshots.last?.date == date.addingTimeInterval(3))
        #expect(try Data(contentsOf: corrupt) == bytes)
        await #expect(throws: LauncherLibrary.Failure.invalidSnapshot) { try await store.previewRestore(id: firstID) }
        await #expect(throws: LauncherLibrary.Failure.invalidSnapshot) { try await store.previewRestore(id: "../library") }
    }

    @Test func rejectsAStalePreviewAfterAnotherEditorChangesTheLibrary() async throws {
        let location = makeLocation()
        defer { try? FileManager.default.removeItem(at: location.directory) }
        let store = location.store
        let listing = try await store.createSnapshot()
        let snapshot = try #require(listing.snapshots.first)
        _ = try await store.edit(.addGroup(id: "work", name: "工作"))
        let preview = try await store.previewRestore(id: snapshot.id)
        let other = LauncherLibraryStore(repository: location.repository)
        let latest = try await other.edit(.addGroup(id: "home", name: "生活"))

        await #expect(throws: LauncherLibrary.Failure.snapshotPreviewExpired) { try await store.restore(preview) }
        #expect(try location.repository.read() == latest)
        #expect(try await store.snapshots().snapshots.contains { $0.kind == .beforeRestore } == false)
    }

    @Test func keepsTheSourceAndRollbackPointWhenRestoringAtCapacity() async throws {
        let location = makeLocation()
        defer { try? FileManager.default.removeItem(at: location.directory) }
        let store = location.store
        let date = Date(timeIntervalSince1970: 1_750_000_000)
        let initial = try await store.createSnapshot(at: date)
        let oldest = try #require(initial.snapshots.first)
        _ = try await store.edit(.removeItem("com.apple.calculator"), at: date.addingTimeInterval(1))
        for offset in 2...6 {
            _ = try await store.createSnapshot(at: date.addingTimeInterval(Double(offset)))
        }

        let preview = try await store.previewRestore(id: oldest.id)
        _ = try await store.restore(preview, at: date.addingTimeInterval(7))

        let retained = try await store.snapshots().snapshots
        #expect(retained.count == 7)
        #expect(retained.contains(oldest))
        #expect(retained.first?.kind == .beforeRestore)
    }

    @Test func archivesTheExactBytesOfADamagedLibraryBeforeReplacingIt() async throws {
        let location = makeLocation()
        defer { try? FileManager.default.removeItem(at: location.directory) }
        let store = location.store
        let kept = try await store.edit(.addGroup(id: "work", name: "工作"))
        let listing = try await store.createSnapshot()
        let snapshot = try #require(listing.snapshots.first { $0.kind == .manual })
        let damaged = Data([0x7B, 0x0D, 0x0A, 0xFF])
        try damaged.write(to: location.directory.appendingPathComponent("library.json"), options: .atomic)

        let preview = try await store.previewRestore(id: snapshot.id)
        #expect(preview.currentFileIsDamaged)
        #expect(try await store.restore(preview) == kept)

        let recovery = location.directory.appendingPathComponent("Recovery")
        let files = try FileManager.default.contentsOfDirectory(at: recovery, includingPropertiesForKeys: nil)
        #expect(files.count == 1)
        let archive = try #require(files.first)
        #expect(try Data(contentsOf: archive) == damaged)
    }

    @Test func stopsRestoreWhenTheExistingLibraryCannotBeBackedUp() async throws {
        let location = makeLocation()
        defer { try? FileManager.default.removeItem(at: location.directory) }
        let store = location.store
        let listing = try await store.createSnapshot()
        let snapshot = try #require(listing.snapshots.first)
        _ = try await store.edit(.addGroup(id: "work", name: "工作"))
        let preview = try await store.previewRestore(id: snapshot.id)
        // Make the recovery directory unavailable while leaving the selected backup readable.
        let recovery = location.directory.appendingPathComponent("Recovery")
        try Data("occupied".utf8).write(to: recovery)
        let file = location.directory.appendingPathComponent("library.json")
        let damaged = Data("{\"schemaVersion\":".utf8)
        try damaged.write(to: file, options: .atomic)
        let damagedPreview = try await store.previewRestore(id: snapshot.id)

        #expect(damagedPreview.currentFileIsDamaged)
        await #expect(throws: LauncherLibrary.Failure.snapshotPreviewExpired) { try await store.restore(preview) }
        await #expect(throws: LauncherLibrary.Failure.snapshotUnavailable) { try await store.restore(damagedPreview) }
        #expect(try Data(contentsOf: file) == damaged)
    }

    private func makeLocation() -> (directory: URL, repository: LauncherLibraryRepository, store: LauncherLibraryStore) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let repository = LauncherLibraryRepository(file: directory.appendingPathComponent("library.json"))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return (directory, repository, LauncherLibraryStore(repository: repository, snapshotCalendar: calendar))
    }
}

import Foundation
import KeyboardMappingRules
import MacToolsCore
import Testing

struct LocalKeyboardMappingTests {
    private enum Injected: Error, Equatable { case write, journal }

    private final class Hardware: LocalKeyboardMappingHardware {
        var boot = "boot"
        var connected: LocalKeyboardDevice?
        var current = [MappingRow(source: 7, destination: 9)]
        var writes: [[MappingRow]] = []
        var mayWrite: () -> Bool = { true }
        var released = true
        var interruptAfterWrite = false

        init(device: LocalKeyboardDevice) { connected = device }

        func bootSession() -> String { boot }
        func currentDevice(_ service: UInt64) -> LocalKeyboardDevice? {
            connected?.id == service ? connected : nil
        }
        func mapping(for device: LocalKeyboardDevice) -> [MappingRow] { current }
        func modifiersReleased() -> Bool { released }
        func replace(_ expected: [MappingRow], with rows: [MappingRow], for device: LocalKeyboardDevice, boot: String) throws {
            #expect(mayWrite())
            #expect(expected == current)
            #expect(device == connected)
            #expect(boot == self.boot)
            writes.append(rows)
            current = rows
            if interruptAfterWrite { throw Injected.write }
        }
    }

    private final class Journal: LocalKeyboardMappingJournal {
        var saved: LocalKeyboardMappingRecord?
        var writable = true
        var didBegin: () -> Void = {}
        var archived: [LocalKeyboardMappingRecord] = []

        func load() -> LocalKeyboardMappingRecord? { saved }
        func begin(_ record: LocalKeyboardMappingRecord) throws {
            if !writable { throw Injected.journal }
            saved = record
            didBegin()
        }
        func finish(_ record: LocalKeyboardMappingRecord) throws {
            #expect(saved?.matches(record) == true)
            saved = nil
        }
        func archive(_ record: LocalKeyboardMappingRecord) throws {
            try finish(record)
            archived.append(record)
        }
    }

    private struct Fixture {
        let device = LocalKeyboardDevice(id: 31, name: "Test keyboard", transport: .usb)!
        let journal = Journal()
        let hardware: Hardware
        var mapping: LocalKeyboardMapping { LocalKeyboardMapping(hardware: hardware, journal: journal) }
        let sides = MappingSides(left: true, right: true)

        init() {
            hardware = Hardware(device: device)
            hardware.mayWrite = { [weak journal] in journal?.saved != nil }
        }
    }

    @Test func journalsBeforeWritingAndVerifiesRecoveryOfOnlyTheOriginalTarget() throws {
        let fixture = Fixture()
        let original = fixture.hardware.current

        let record = try fixture.mapping.apply(fixture.sides, to: fixture.device)

        #expect(fixture.journal.saved?.matches(record) == true)
        #expect(fixture.hardware.writes.count == 1)
        #expect(fixture.hardware.current.contains(original[0]))
        #expect(fixture.hardware.current.count == original.count + 4)
        #expect(throws: LocalKeyboardMapping.Failure.recoveryPending) {
            try fixture.mapping.apply(fixture.sides, to: fixture.device)
        }

        let recovery = try fixture.mapping.recover()
        #expect(recovery == .restored)
        #expect(fixture.hardware.current == original)
        #expect(fixture.hardware.writes.count == 2)
        #expect(fixture.journal.saved == nil)
        #expect(try fixture.mapping.recover() == .nothingPending)
    }

    @Test func noMappingWriteIfTheJournalFailsOrModifiersAreHeld() throws {
        let fixture = Fixture()
        fixture.journal.writable = false
        #expect(throws: Injected.journal) {
            try fixture.mapping.apply(fixture.sides, to: fixture.device)
        }
        #expect(fixture.hardware.writes.isEmpty)
        #expect(fixture.journal.saved == nil)

        fixture.journal.writable = true
        fixture.hardware.released = false
        #expect(throws: LocalKeyboardMapping.Failure.modifiersHeld) {
            try fixture.mapping.apply(fixture.sides, to: fixture.device)
        }
        #expect(fixture.hardware.writes.isEmpty)
        #expect(fixture.journal.saved == nil)
    }

    @Test func interruptedWriteRemainsRecoverableAndReadBack() throws {
        let fixture = Fixture()
        let original = fixture.hardware.current
        fixture.hardware.interruptAfterWrite = true
        #expect(throws: Injected.write) {
            try fixture.mapping.apply(fixture.sides, to: fixture.device)
        }
        let pending = try #require(fixture.journal.saved)
        #expect(fixture.hardware.current == pending.transaction.applied)

        fixture.hardware.interruptAfterWrite = false
        #expect(try fixture.mapping.recover() == .restored)
        #expect(fixture.hardware.current == original)
    }

    @Test func verifiesTheOriginalAgainAfterSavingBeforeTouchingHardware() throws {
        let fixture = Fixture()
        let thirdParty = [MappingRow(source: 44, destination: 75)]
        fixture.journal.didBegin = { [hardware = fixture.hardware] in hardware.current = thirdParty }

        #expect(throws: LocalKeyboardMapping.Failure.mappingChanged) {
            try fixture.mapping.apply(fixture.sides, to: fixture.device)
        }
        #expect(fixture.hardware.writes.isEmpty)
        #expect(fixture.hardware.current == thirdParty)
        #expect(fixture.journal.saved != nil)
    }

    @Test func neverOverwritesAnUnrelatedChangeOrAReplacementDevice() throws {
        let fixture = Fixture()
        let record = try fixture.mapping.apply(fixture.sides, to: fixture.device)
        fixture.hardware.current = [MappingRow(source: 80, destination: 81)]

        #expect(throws: LocalKeyboardMapping.Failure.mappingChanged) { try fixture.mapping.recover() }
        #expect(fixture.journal.saved?.matches(record) == true)
        #expect(fixture.hardware.writes.count == 1)

        fixture.hardware.connected = LocalKeyboardDevice(id: fixture.device.id, name: "Other keyboard", transport: .usb)
        #expect(throws: LocalKeyboardMapping.Failure.deviceUnavailable) { try fixture.mapping.recover() }
        #expect(fixture.journal.saved?.matches(record) == true)
        #expect(fixture.hardware.writes.count == 1)

        fixture.hardware.boot = "other boot"
        #expect(throws: LocalKeyboardMapping.Failure.differentBoot) { try fixture.mapping.recover() }
        #expect(fixture.journal.saved?.matches(record) == true)
        #expect(fixture.hardware.writes.count == 1)
    }

    @Test func clearsOnlyTheVerifiedOriginalWhenAnotherProcessAlreadyRestoredIt() throws {
        let fixture = Fixture()
        let record = try fixture.mapping.apply(fixture.sides, to: fixture.device)
        fixture.hardware.current = record.transaction.original

        #expect(try fixture.mapping.recover() == .alreadyRestored)
        #expect(fixture.hardware.writes.count == 1)
        #expect(fixture.journal.saved == nil)
    }

    @Test func persistsRecoveryAcrossInstancesAndPreservesAnExistingRecord() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let repository = LocalKeyboardRecoveryRepository(directory: directory)
        let fixture = Fixture()
        let record = try fixture.mapping.apply(fixture.sides, to: fixture.device)
        #expect(try repository.load() == nil)

        try repository.begin(record)
        let reopened = LocalKeyboardRecoveryRepository(directory: directory)
        #expect(try reopened.load()?.matches(record) == true)
        #expect(throws: LocalKeyboardRecoveryRepository.Failure.occupied) { try reopened.begin(record) }
        #expect(try repository.load()?.matches(record) == true)

        try reopened.finish(record)
        #expect(try repository.load() == nil)
    }

    @Test func onlyArchivesAfterTheExactServiceTerminationIsVerified() throws {
        let fixture = Fixture()
        let record = try fixture.mapping.apply(fixture.sides, to: fixture.device)
        #expect(try fixture.mapping.retire(.serviceTerminated(90)) == nil)
        #expect(throws: LocalKeyboardMapping.Failure.deviceUnavailable) {
            try fixture.mapping.retire(.serviceTerminated(fixture.device.id))
        }
        #expect(fixture.journal.saved?.matches(record) == true)

        fixture.hardware.connected = nil
        #expect(throws: LocalKeyboardMapping.Failure.deviceUnavailable) { try fixture.mapping.recover() }
        #expect(fixture.journal.archived.isEmpty)

        #expect(try fixture.mapping.retire(.serviceTerminated(fixture.device.id)) == .removedServiceArchived)
        #expect(fixture.journal.archived.first?.matches(record) == true)
        #expect(fixture.journal.saved == nil)
        #expect(fixture.hardware.writes.count == 1)
    }

    @Test func archivesAnOldBootWithoutContactingAReplacementKeyboard() throws {
        let fixture = Fixture()
        let record = try fixture.mapping.apply(fixture.sides, to: fixture.device)
        #expect(try fixture.mapping.retire(.bootChanged) == nil)

        fixture.hardware.boot = "next"
        fixture.hardware.connected = LocalKeyboardDevice(id: fixture.device.id, name: "Another keyboard", transport: .usb)
        #expect(try fixture.mapping.retire(.bootChanged) == .previousBootArchived)
        #expect(fixture.journal.archived.first?.matches(record) == true)
        #expect(fixture.hardware.writes.count == 1)
    }

    @Test func keepsArchivedRecoveryEvidenceAcrossMultipleTransactions() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let repository = LocalKeyboardRecoveryRepository(directory: directory)
        let fixture = Fixture()
        let record = try fixture.mapping.apply(fixture.sides, to: fixture.device)

        try repository.begin(record)
        try repository.archive(record)
        try repository.begin(record)
        try repository.archive(record)

        let archive = directory.appendingPathComponent("Archive")
        let files = try FileManager.default.contentsOfDirectory(at: archive, includingPropertiesForKeys: nil)
        #expect(files.count == 2)
        #expect(try repository.load() == nil)
        for file in files {
            let saved = try JSONDecoder().decode(LocalKeyboardMappingRecord.self, from: Data(contentsOf: file))
            #expect(saved.matches(record))
        }
    }
}

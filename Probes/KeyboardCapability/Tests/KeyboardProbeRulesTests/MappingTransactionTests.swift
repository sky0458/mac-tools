import KeyboardProbeRules
import Testing

struct MappingTransactionTests {
    private let existing = MappingRow(source: 0x7000000E0, destination: 0x7000000E4)

    @Test func preservesUnrelatedRowsAndRecognizesReorderedReadback() throws {
        let record = try #require(MappingTransaction(boot: "test-boot", service: 42, original: [existing]))
        #expect(record.original == [existing])
        #expect(record.applied.contains(existing))
        #expect(record.applied.contains(MappingRow(
            source: MappingTransaction.leftOption, destination: MappingTransaction.leftCommand
        )))
        #expect(record.applied.contains(MappingRow(
            source: MappingTransaction.leftCommand, destination: MappingTransaction.leftOption
        )))
        #expect(record.recovery(boot: "test-boot", service: 42, current: Array(record.applied.reversed())) == .restoreOriginal)
        #expect(record.recovery(boot: "test-boot", service: 42, current: [existing]) == .alreadyRestored)
    }

    @Test func neverRestoresToReplacementOrOverThirdPartyChange() throws {
        let record = try #require(MappingTransaction(boot: "test-boot", service: 42, original: [existing]))
        #expect(record.recovery(boot: "next-boot", service: 42, current: record.applied) == .conflict)
        #expect(record.recovery(boot: "test-boot", service: 43, current: record.applied) == .conflict)
        #expect(record.recovery(boot: "test-boot", service: 42, current: []) == .conflict)
    }

    @Test func skipsAlreadyAppliedAndRejectsDuplicateSources() throws {
        let record = try #require(MappingTransaction(boot: "test-boot", service: 42, original: []))
        #expect(MappingTransaction(boot: "test-boot", service: 42, original: record.applied) == nil)
        #expect(MappingTransaction(boot: "test-boot", service: 42, original: [existing, existing]) == nil)
    }
}

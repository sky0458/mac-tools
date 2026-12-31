import Foundation
import KeyboardMappingRules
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

    @Test func decodesTheLegacyWireRecordAndOmitsSidesWhenEncoding() throws {
        let legacy = Data("""
            {"version":1,"boot":"test-boot","service":42,"original":[],"applied":[
                {"HIDKeyboardModifierMappingSrc":30064771298,"HIDKeyboardModifierMappingDst":30064771299},
                {"HIDKeyboardModifierMappingSrc":30064771299,"HIDKeyboardModifierMappingDst":30064771298}
            ]}
            """.utf8)
        let record = try JSONDecoder().decode(MappingTransaction.self, from: legacy)
        let encoded = try JSONEncoder().encode(record)
        let keys = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])

        #expect(record.version == 1)
        #expect(record.sides == nil)
        #expect(keys["sides"] == nil)
        #expect(record.recovery(boot: "test-boot", service: 42, current: record.applied) == .restoreOriginal)
    }

    @Test func rightOnlyAndBothSidesChangeOnlyTheSelectedSourceRows() throws {
        let leftCustom = MappingRow(source: MappingTransaction.leftOption, destination: existing.source)
        let rightCustom = MappingRow(source: MappingTransaction.rightCommand, destination: existing.source)
        let original = [leftCustom, existing, rightCustom]
        let rightOnly = try #require(MappingTransaction(
            boot: "test-boot", service: 42, original: original, sides: MappingSides(left: false, right: true)
        ))
        let both = try #require(MappingTransaction(
            boot: "test-boot", service: 42, original: original, sides: MappingSides(left: true, right: true)
        ))
        let rightSwap = [
            MappingRow(source: MappingTransaction.rightOption, destination: MappingTransaction.rightCommand),
            MappingRow(source: MappingTransaction.rightCommand, destination: MappingTransaction.rightOption),
        ]
        let leftSwap = [
            MappingRow(source: MappingTransaction.leftOption, destination: MappingTransaction.leftCommand),
            MappingRow(source: MappingTransaction.leftCommand, destination: MappingTransaction.leftOption),
        ]

        #expect(rightOnly.version == 2)
        #expect(rightOnly.sides == MappingSides(left: false, right: true))
        #expect(rightOnly.original == original)
        #expect(MappingTransaction.sameMapping(rightOnly.applied, [leftCustom, existing] + rightSwap))
        #expect(MappingTransaction.sameMapping(both.applied, [existing] + leftSwap + rightSwap))
        #expect(rightOnly.recovery(boot: "test-boot", service: 42, current: original) == .alreadyRestored)
        #expect(both.recovery(boot: "test-boot", service: 42, current: both.applied) == .restoreOriginal)
        #expect(both.recovery(boot: "test-boot", service: 42, current: rightOnly.applied) == .conflict)
    }

    @Test func rejectsInvalidOrUnchangedVersionTwoPlans() throws {
        let enabled = MappingSides(left: false, right: true)
        let record = try #require(MappingTransaction(boot: "test-boot", service: 42, original: [], sides: enabled))

        #expect(MappingTransaction(boot: " ", service: 42, original: [], sides: enabled) == nil)
        #expect(MappingTransaction(boot: "test-boot", service: 0, original: [], sides: enabled) == nil)
        #expect(MappingTransaction(boot: "test-boot", service: 42, original: [existing, existing], sides: enabled) == nil)
        #expect(MappingTransaction(boot: "test-boot", service: 42, original: record.applied, sides: enabled) == nil)
        #expect(MappingTransaction(
            boot: "test-boot", service: 42, original: [], sides: MappingSides(left: false, right: false)
        ) == nil)
    }

    @Test func versionTwoRecoveryRequiresMatchingVersionOptionsAndAppliedRows() throws {
        let fresh = try #require(MappingTransaction(
            boot: "test-boot", service: 42, original: [existing], sides: MappingSides(left: false, right: true)
        ))
        let encoded = try JSONEncoder().encode(fresh)
        let roundTripped = try JSONDecoder().decode(MappingTransaction.self, from: encoded)
        #expect(roundTripped.recovery(boot: "test-boot", service: 42, current: fresh.applied) == .restoreOriginal)

        var fields = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        fields.removeValue(forKey: "sides")
        try expectConflictingRecovery(fields, current: fresh.applied)

        fields["sides"] = ["left": true, "right": false]
        try expectConflictingRecovery(fields, current: fresh.applied)

        fields["sides"] = ["left": false, "right": true]
        fields["applied"] = []
        try expectConflictingRecovery(fields, current: [])

        let originalFields = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        fields = originalFields
        fields["version"] = 1
        try expectConflictingRecovery(fields, current: fresh.applied)

        fields["version"] = 3
        try expectConflictingRecovery(fields, current: fresh.applied)
    }

    private func expectConflictingRecovery(_ fields: [String: Any], current: [MappingRow]) throws {
        let data = try JSONSerialization.data(withJSONObject: fields)
        let record = try JSONDecoder().decode(MappingTransaction.self, from: data)
        #expect(record.recovery(boot: "test-boot", service: 42, current: current) == .conflict)
    }
}

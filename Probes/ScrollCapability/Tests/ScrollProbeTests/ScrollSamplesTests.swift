import ScrollProbeRules
import Testing

struct ScrollSamplesTests {
    @Test func classifiesByEvidenceOnly() {
        #expect(ScrollOrigin.classify(trackpadEvidence: false, mouseEvidence: false) == .unknown)
        #expect(ScrollOrigin.classify(trackpadEvidence: false, mouseEvidence: true) == .mouse)
        #expect(ScrollOrigin.classify(trackpadEvidence: true, mouseEvidence: false) == .trackpad)
        #expect(ScrollOrigin.classify(trackpadEvidence: true, mouseEvidence: true) == .trackpad)
    }

    @Test func keepsMomentumAndContinuityIndependent() {
        var samples = ScrollSamples()
        samples.record(sender: 1, continuous: true, momentum: true, vertical: true, horizontal: false)
        samples.record(sender: 1, continuous: true, momentum: false, vertical: true, horizontal: true)
        samples.record(sender: 2, continuous: false, momentum: false, vertical: false, horizontal: true)
        #expect(samples.senders.count == 2)
        let first = samples.senders.first?.counts
        #expect(first?.total == 2)
        #expect(first?.momentum == 1)
        #expect(first?.vertical == 2)
        #expect(first?.horizontal == 1)
        #expect(samples.senders.last?.counts.discrete == 1)
    }

    @Test func boundsSenderStorageAndCountsUnknownEvents() {
        var samples = ScrollSamples()
        for sender in 1...10 {
            samples.record(sender: UInt64(sender), continuous: false, momentum: false, vertical: true, horizontal: false)
        }
        samples.record(sender: 0, continuous: true, momentum: true, vertical: true, horizontal: false)
        #expect(samples.senders.count == 8)
        #expect(samples.unassigned.total == 3)
        #expect(samples.unassigned.momentum == 1)
    }
}

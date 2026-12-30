import MacToolsCore
import Testing

struct ModuleStatusTests {
    @Test func distinguishesIntentAuthorizationAndRealExecution() {
        #expect(ModuleStatus(enabled: false, authorized: true, runtime: .idle) == .off)
        #expect(ModuleStatus(enabled: true, authorized: false, runtime: .running) == .waitingForPermission)
        #expect(ModuleStatus(enabled: true, authorized: true, runtime: .idle) == .ready)
        #expect(ModuleStatus(enabled: true, authorized: true, runtime: .running) == .running)
        #expect(ModuleStatus(enabled: true, authorized: true, runtime: .paused) == .paused)
        #expect(ModuleStatus(enabled: false, authorized: false, runtime: .needsAttention) == .needsAttention)
    }

    @Test func bypassesEveryServiceBeforeRecoveryAndContinuesAfterFailure() {
        enum RecoveryError: Error { case busy }
        var order: [String] = []
        let participants = [
            InputPauseParticipant(bypass: { order.append("bypass-remote") }, recover: {
                order.append("restore-remote")
                throw RecoveryError.busy
            }),
            InputPauseParticipant(bypass: { order.append("bypass-local") }, recover: {
                order.append("restore-local")
            }),
        ]
        let failures = InputPauseSequence.run(participants)
        #expect(order == ["bypass-remote", "bypass-local", "restore-remote", "restore-local"])
        #expect(failures.count == 1)
        #expect(failures.first is RecoveryError)
        #expect(InputPauseSequence.run([]).isEmpty)
    }
}

/// The caller provides idempotent operations for the active input services.
public struct InputPauseParticipant {
    let bypass: () -> Void
    let recover: () throws -> Void

    public init(bypass: @escaping () -> Void, recover: @escaping () throws -> Void) {
        self.bypass = bypass
        self.recover = recover
    }
}

public enum InputPauseSequence {
    /// Returns the recovery failures. All participants are put into bypass before any recovery begins.
    public static func run(_ participants: [InputPauseParticipant]) -> [Error] {
        for participant in participants {
            participant.bypass()
        }
        var failures: [Error] = []
        for participant in participants {
            do {
                try participant.recover()
            } catch {
                failures.append(error)
            }
        }
        return failures
    }
}

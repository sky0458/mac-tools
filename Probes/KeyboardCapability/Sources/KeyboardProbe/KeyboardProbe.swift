#if os(macOS)
import Darwin
import Foundation
import KeyboardHIDBridge

@main
enum KeyboardProbe {
    static func main() {
        do {
            try run()
        } catch {
            FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
            exit(1)
        }
    }

    private static func run() throws {
        let arguments = Array(CommandLine.arguments.dropFirst())
        if arguments == ["--request-access"] {
            _ = MKRequestInputMonitoring()
        }
        guard MKInputMonitoringGranted() else {
            throw ProbeError.message("Turn on Input Monitoring using --request-access, then rerun.")
        }
        let handler = KeyboardProbeHandler()
        switch arguments {
        case [], ["--request-access"]:
            printChoices(try handler.candidates())
        case ["--recover"]:
            let store = try RecoveryStore()
            guard let record = try store.load() else {
                print("No pending recovery.")
                return
            }
            try handler.recover(record, store: store)
            print("Original mapping verified.")
        case ["--apply"]:
            let store = try RecoveryStore()
            guard try store.load() == nil else { throw ProbeError.message("Recovery is pending. Run --recover.") }
            let choices = try handler.candidates()
            printChoices(choices)
            guard !choices.isEmpty else { return }
            print("Choose the number of the external keyboard. Return without a number cancels.")
            guard let line = readLine(), let number = Int(line), (1...choices.count).contains(number) else { return }
            let choice = choices[number - 1]
            print("Only \(choice.name) (\(choice.transport)) will temporarily swap left Option and Command.")
            print("Type SWAP and press Return to apply.")
            guard readLine() == "SWAP" else { return }
            let record = try handler.apply(to: choice, store: store)
            print("Mapping verified. Test on the selected keyboard, then press Return to restore.")
            _ = readLine()
            try handler.recover(record, store: store)
            print("Original mapping verified.")
        default:
            throw ProbeError.message("Usage: KeyboardProbe [--request-access | --apply | --recover]")
        }
    }

    private static func printChoices(_ choices: [KeyboardProbeHandler.Candidate]) {
        if choices.isEmpty { print("No unambiguously external keyboard is available.") }
        for (index, device) in choices.enumerated() {
            print("\(index + 1). \(device.name) (\(device.transport))")
        }
    }
}
#else
@main
enum KeyboardProbe {
    static func main() { print("KeyboardProbe requires an interactive macOS session.") }
}
#endif

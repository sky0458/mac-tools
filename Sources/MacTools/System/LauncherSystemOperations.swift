#if os(macOS)
import Foundation
import MacToolsCore

/// Runs fixed macOS operations and reports whether the authorized system command completed.
enum LauncherSystemOperations {
    @concurrent
    static func run(_ action: LauncherSystemAction) async -> Bool {
        guard !Task.isCancelled else { return false }
        let command: (program: String, arguments: [String]) = switch action {
        case .sleep: ("/usr/bin/pmset", ["sleepnow"])
        case .sleepDisplay: ("/usr/bin/pmset", ["displaysleepnow"])
        case .restart: ("/usr/bin/osascript", ["-e", #"tell application "System Events" to restart"#])
        case .shutDown: ("/usr/bin/osascript", ["-e", #"tell application "System Events" to shut down"#])
        case .logOut: ("/usr/bin/osascript", ["-e", #"tell application "System Events" to log out"#])
        case .emptyTrash: ("/usr/bin/osascript", ["-e", #"tell application "Finder" to empty the trash"#])
        }
        return await withCheckedContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: command.program)
            process.arguments = command.arguments
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            process.terminationHandler = { task in
                continuation.resume(returning: task.terminationReason == .exit && task.terminationStatus == 0)
            }
            do {
                try process.run()
            } catch {
                process.terminationHandler = nil
                continuation.resume(returning: false)
            }
        }
    }
}
#endif

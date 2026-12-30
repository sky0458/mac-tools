#if os(macOS)
import CoreGraphics
import Darwin

@main
enum ScrollProbe {
    static func main() {
        if CommandLine.arguments.dropFirst() == ["--request-access"] {
            _ = CGRequestListenEventAccess()
        }
        guard CGPreflightListenEventAccess() else {
            print("Input Monitoring is off. Use --request-access to open the system permission flow.")
            exit(1)
        }
        guard ScrollSampler().run(seconds: 20) else { exit(1) }
    }
}
#else
@main
enum ScrollProbe {
    static func main() { print("ScrollProbe requires an interactive macOS session.") }
}
#endif

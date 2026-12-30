#if os(macOS)
import CoreGraphics
import Darwin
import RemoteProbeRules
import SessionTapProbe

@main
enum RemoteSessionProbe {
    static func main() {
        if CommandLine.arguments.dropFirst() == ["--request-access"] {
            _ = CGRequestListenEventAccess()
        }
        guard CGPreflightListenEventAccess() else {
            print("Input Monitoring is off. Use --request-access for the system permission flow.")
            exit(1)
        }
        var sample = RemoteModifierSample()
        print("Observing the shared login session for 30 seconds. No events are changed or reposted.")
        let result = ListenOnlySession.capture(
            events: [.flagsChanged, .keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown,
                     .leftMouseDragged, .rightMouseDragged, .otherMouseDragged, .scrollWheel],
            seconds: 30
        ) { type, event in
            let flags = event.flags
            let modifiers = ModifierSnapshot(control: flags.contains(.maskControl),
                                             option: flags.contains(.maskAlternate),
                                             command: flags.contains(.maskCommand))
            sample.observe(kind(type, event: event), modifiers: modifiers)
        }
        print("tap=\(result.rawValue) inputMonitoring=\(CGPreflightListenEventAccess())")
        print("modifierChanges=\(sample.modifierChanges) optionTab=\(sample.optionTabCount) optionC=\(sample.optionCCount)")
        print("pointerWithOption=\(sample.pointerWithOption) pointerWithCommand=\(sample.pointerWithCommand)")
        if let latest = sample.latest {
            let projected = latest.projected
            print("projectedLastChange: control=\(projected.control) option=\(projected.option) command=\(projected.command)")
        }
        if result == .unavailable { exit(1) }
    }

    private static func kind(_ type: CGEventType, event: CGEvent) -> RemoteModifierSample.Kind {
        switch type {
        case .flagsChanged: .flagsChanged
        case .keyDown:
            switch event.getIntegerValueField(.keyboardEventKeycode) {
            case 0x30: .tab
            case 0x08: .c
            default: .otherKey
            }
        case .leftMouseDown, .rightMouseDown, .otherMouseDown: .click
        case .leftMouseDragged, .rightMouseDragged, .otherMouseDragged: .drag
        case .scrollWheel: .scroll
        default: .otherKey
        }
    }
}
#else
@main
enum RemoteSessionProbe {
    static func main() { print("RemoteSessionProbe requires an interactive macOS session.") }
}
#endif

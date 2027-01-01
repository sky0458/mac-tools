#if os(macOS)
import ApplicationServices
import CoreGraphics

@MainActor
enum MenuBarItemActivation {
    static func press(at point: CGPoint, ownedBy pid: Int32) -> Bool {
        guard AXIsProcessTrusted() else { return false }
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.15)
        var item: AXUIElement?
        guard AXUIElementCopyElementAtPosition(system, Float(point.x), Float(point.y), &item) == .success,
              let item else { return false }
        AXUIElementSetMessagingTimeout(item, 0.15)
        var owner: pid_t = 0
        var role: CFTypeRef?
        guard AXUIElementGetPid(item, &owner) == .success, owner == pid,
              AXUIElementCopyAttributeValue(item, kAXRoleAttribute as CFString, &role) == .success,
              let role = role as? String, role == (kAXMenuBarItemRole as String) || role == "AXMenuExtra" else { return false }
        return AXUIElementPerformAction(item, kAXPressAction as CFString) == .success
    }
}
#endif

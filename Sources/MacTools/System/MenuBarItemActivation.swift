#if os(macOS)
import AppKit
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

    static func pressNative(at point: CGPoint, ownedBy pid: Int32) -> Bool {
        guard AXIsProcessTrusted() else { return false }
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.15)
        var result: AXUIElement?
        guard AXUIElementCopyElementAtPosition(system, Float(point.x), Float(point.y), &result) == .success,
              let element = result, let owner = MenuBarAccessibilityInventory.owner(of: element) else { return false }
        AXUIElementSetMessagingTimeout(element, 0.15)
        if owner == pid {
            var role: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &role) == .success,
                  let role = role as? String,
                  [kAXMenuBarItemRole, "AXMenuExtra", kAXButtonRole].contains(role) else { return false }
            return AXUIElementPerformAction(element, kAXPressAction as CFString) == .success
        }

        // The exact agent view may host a pressable element from the selected owner.
        guard NSRunningApplication(processIdentifier: owner)?.bundleIdentifier == MenuBarAccessibilityInventory.agentBundle,
              let children = MenuBarAccessibilityInventory.children(of: element),
              children.contains(where: { MenuBarAccessibilityInventory.owner(of: $0) == pid }) else { return false }
        return AXUIElementPerformAction(element, kAXPressAction as CFString) == .success
    }
}
#endif

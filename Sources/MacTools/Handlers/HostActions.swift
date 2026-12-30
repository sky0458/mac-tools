#if os(macOS)
import AppKit
import SwiftUI

/// Handles application commands. The settings window is only created when requested.
@MainActor
final class HostActions {
    private var settings: NSWindowController?

    func openSettings() {
        if settings == nil {
            let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
            let window = NSWindow(contentViewController: NSHostingController(rootView: HostSettingsView(version: version)))
            window.title = "桌面工具箱设置"
            window.styleMask = [.titled, .closable, .miniaturizable]
            window.isReleasedWhenClosed = false
            window.setContentSize(NSSize(width: 480, height: 240))
            window.center()
            settings = NSWindowController(window: window)
        }
        settings?.showWindow(nil)
        NSApp.activate()
        settings?.window?.makeKeyAndOrderFront(nil)
    }

    func quit() {
        NSApp.terminate(nil)
    }
}
#endif

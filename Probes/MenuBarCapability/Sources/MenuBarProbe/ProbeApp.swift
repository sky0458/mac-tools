#if os(macOS)
import AppKit
import ProbeRules

@main
@MainActor
enum ProbeApp {
    static func main() {
        let application = NSApplication.shared
        let controller = ProbeController()
        application.setActivationPolicy(.regular)
        application.delegate = controller
        withExtendedLifetime(controller) { application.run() }
    }
}

@MainActor
private final class ProbeController: NSObject, NSApplicationDelegate {
    private let handler = ProbeHandler()
    private let status = NSTextField(wrappingLabelWithString: "等待读取菜单栏。")
    private let spiStatus = NSTextField(wrappingLabelWithString: "尚未探查 CGS。")
    private var window: NSWindow?
    private var movingItem: NSStatusItem?
    private var anchorItem: NSStatusItem?
    private var screenObserver: (any NSObjectProtocol)?
    private var spaceObserver: (any NSObjectProtocol)?

    func applicationDidFinishLaunching(_ notification: Notification) {
        movingItem = makeStatusItem(title: "M0A", label: "可移动探针 M0A")
        anchorItem = makeStatusItem(title: "M0B", label: "锚点探针 M0B")
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.environmentChanged() }
        }
        spaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.environmentChanged() }
        }
        installMenu()
        showProbe()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showProbe()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        if let spaceObserver { NSWorkspace.shared.notificationCenter.removeObserver(spaceObserver) }
        for item in [movingItem, anchorItem].compactMap({ $0 }) {
            NSStatusBar.system.removeStatusItem(item)
        }
    }

    private func makeStatusItem(title: String, label: String) -> NSStatusItem {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.title = title
        item.button?.setAccessibilityLabel(label)
        return item
    }

    private func installMenu() {
        let menu = NSMenu()
        let applicationItem = NSMenuItem()
        let applicationMenu = NSMenu()
        let showItem = applicationMenu.addItem(withTitle: "显示探针窗口", action: #selector(showProbe), keyEquivalent: "0")
        showItem.target = self
        applicationMenu.addItem(.separator())
        applicationMenu.addItem(withTitle: "退出样机", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        applicationItem.submenu = applicationMenu
        menu.addItem(applicationItem)
        NSApp.mainMenu = menu
    }

    @objc private func showProbe() {
        if window == nil {
            let panel = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 570, height: 250),
                styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false
            )
            panel.title = "菜单栏能力样机"
            panel.isReleasedWhenClosed = false
            let instructions = NSTextField(wrappingLabelWithString:
                "保持两项同屏可见。记录起点，再按住 ⌘ 拖动 M0A 越过 M0B。核对移动后把 M0A 拖回原来一侧。")
            let controls = NSStackView(views: [
                button("读取状态", #selector(inspect)),
                button("记录起点", #selector(recordStart)),
                button("核对移动", #selector(checkMoved)),
                button("核对恢复", #selector(checkRestored)),
            ])
            controls.orientation = .horizontal
            let content = NSStackView(views: [
                instructions, controls, status, button("探查 CGS（只读）", #selector(inspectCGS)), spiStatus,
            ])
            content.orientation = .vertical
            content.alignment = .leading
            content.spacing = 14
            content.translatesAutoresizingMaskIntoConstraints = false
            guard let view = panel.contentView else { return }
            view.addSubview(content)
            NSLayoutConstraint.activate([
                content.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
                content.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
                content.topAnchor.constraint(equalTo: view.topAnchor, constant: 20),
            ])
            panel.center()
            window = panel
        }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    private func button(_ title: String, _ action: Selector) -> NSButton {
        NSButton(title: title, target: self, action: action)
    }

    private func id(_ item: NSStatusItem?) -> UInt32? {
        guard let number = item?.button?.window?.windowNumber, number > 0 else { return nil }
        return UInt32(exactly: number)
    }

    @objc private func inspect() {
        status.stringValue = handler.inspect(movingID: id(movingItem), anchorID: id(anchorItem))
    }

    @objc private func inspectCGS() {
        spiStatus.stringValue = handler.inspectPrivateInventory(movingID: id(movingItem), anchorID: id(anchorItem))
    }

    @objc private func recordStart() { check(.start) }
    @objc private func checkMoved() { check(.moved) }
    @objc private func checkRestored() { check(.restored) }

    private func check(_ action: ProbeSession.Check) {
        status.stringValue = handler.check(action, movingID: id(movingItem), anchorID: id(anchorItem))
    }

    private func environmentChanged() {
        handler.invalidate()
        status.stringValue = "显示器或 Space 已切换。请将仍可见的探针手动归位，再记录新起点。"
        spiStatus.stringValue = "系统布局已变化，可重新探查 CGS。"
    }
}
#else
@main
enum ProbeApp {
    static func main() {
        print("MenuBarProbe requires an interactive macOS session.")
    }
}
#endif

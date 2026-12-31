#if os(macOS)
import Combine
import CoreGraphics

/// Starts an explicitly chosen session conversion and releases its held modifiers at the stop boundary.
@MainActor
final class RemoteKeyboardHandler: ObservableObject {
    enum State {
        case off
        case starting
        case running
        case needsAttention
    }

    @Published private(set) var state: State = .off
    @Published private(set) var authorized = false
    @Published private(set) var problem: String?
    @Published private(set) var sessionAvailable = true
    private let accessibility = AccessibilityAdapter()
    private let input: SessionInputCoordinator
    private let claim: @MainActor () -> Bool
    private let releaseClaim: @MainActor () -> Void
    private var processor: RemoteKeyboardProcessor?
    private var generation: UInt64 = 0

    init(
        input: SessionInputCoordinator, claim: @escaping @MainActor () -> Bool,
        releaseClaim: @escaping @MainActor () -> Void
    ) {
        self.input = input
        self.claim = claim
        self.releaseClaim = releaseClaim
    }

    var active: Bool { processor != nil }

    func refresh() {
        authorized = accessibility.granted
        if !authorized && active {
            fail("辅助功能权限已撤回。转换已停止，请松开修饰键。")
        }
    }

    func setSessionAvailable(_ available: Bool) {
        sessionAvailable = available
        if !available && active { stop() }
    }

    func start() {
        guard processor == nil, sessionAvailable else { return }
        authorized = accessibility.granted
        guard authorized else {
            problem = "请先授予辅助功能权限。"
            return
        }
        guard RemoteKeyboardProcessor.modifiersReleased() else {
            problem = "请松开修饰键后再启用转换。"
            return
        }
        guard claim() else {
            problem = "请先恢复本地键盘映射。"
            return
        }

        generation &+= 1
        let current = generation
        guard let processor = RemoteKeyboardProcessor(fault: { [weak self] in
            Task { @MainActor in
                guard let self, self.generation == current else { return }
                self.fail("无法继续投递修饰键。转换已停止，请松开修饰键。")
            }
        }) else {
            releaseClaim()
            state = .needsAttention
            problem = "无法创建会话输入来源。"
            return
        }
        self.processor = processor
        state = .starting
        problem = nil
        input.register(.keyboard, events: Self.events, transform: { type, event in
            processor.transform(type, event)
        }, report: { [weak self] status in
            guard let self, self.generation == current else { return }
            switch status {
            case .running:
                self.state = .running
            case .unavailable:
                self.fail("系统未允许会话输入转换。请检查辅助功能权限。")
            case .stoppedBySystem:
                self.fail("系统已停止会话输入转换，请松开修饰键后重试。")
            }
        })
    }

    func stop() {
        bypass()
        finishStop()
    }

    func bypass() {
        guard let processor else { return }
        generation &+= 1
        processor.bypass()
        input.unregister(.keyboard)
    }

    func finishStop() {
        if let processor {
            processor.releaseModifiers()
            self.processor = nil
            releaseClaim()
        }
        state = .off
        problem = nil
    }

    func openPrivacySettings() {
        if !accessibility.openPrivacySettings() {
            problem = "请在「隐私与安全性 → 辅助功能」中检查授权。"
        }
    }

    private func fail(_ message: String) {
        stop()
        authorized = accessibility.granted
        state = .needsAttention
        problem = message
    }

    private static let events: [CGEventType] = [
        .keyDown, .keyUp, .flagsChanged, .scrollWheel,
        .leftMouseDown, .leftMouseUp, .leftMouseDragged,
        .rightMouseDown, .rightMouseUp, .rightMouseDragged,
        .otherMouseDown, .otherMouseUp, .otherMouseDragged,
    ]
}
#endif

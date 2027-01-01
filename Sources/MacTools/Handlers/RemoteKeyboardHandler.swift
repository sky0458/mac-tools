#if os(macOS)
import Combine
import CoreGraphics
import MacToolsCore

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
    private let claim: @MainActor () async throws -> ExclusiveFileLease
    private let releaseClaim: @MainActor () -> Void
    private var processor: RemoteKeyboardProcessor?
    private var startup: Task<Void, Never>?
    private var lease: ExclusiveFileLease?
    private var generation: UInt64 = 0

    init(
        input: SessionInputCoordinator, claim: @escaping @MainActor () async throws -> ExclusiveFileLease,
        releaseClaim: @escaping @MainActor () -> Void
    ) {
        self.input = input
        self.claim = claim
        self.releaseClaim = releaseClaim
    }

    var active: Bool { state == .starting || processor != nil }

    func refresh() {
        authorized = accessibility.granted
        if !authorized && active {
            fail(localized("辅助功能权限已撤回。转换已停止，请松开修饰键。"))
        }
    }

    func setSessionAvailable(_ available: Bool) {
        sessionAvailable = available
        if !available && active { stop() }
    }

    func start() {
        guard !active, startup == nil, sessionAvailable else { return }
        authorized = accessibility.granted
        guard authorized else {
            problem = localized("请先授予辅助功能权限。")
            return
        }
        guard RemoteKeyboardProcessor.modifiersReleased() else {
            problem = localized("请松开修饰键后再启用转换。")
            return
        }
        generation &+= 1
        let current = generation
        state = .starting
        problem = nil
        startup = Task { [weak self] in
            guard let self else { return }
            await self.activate(generation: current)
        }
    }

    private func activate(generation current: UInt64) async {
        defer { startup = nil }
        do {
            let claimed = try await claim()
            guard current == generation, sessionAvailable, !Task.isCancelled else {
                releaseClaim()
                return
            }
            lease = claimed
        } catch {
            guard current == generation else { return }
            state = .needsAttention
            if let failure = error as? ExclusiveFileLease.Failure, failure == .occupied {
                problem = localized("另一个桌面工具箱实例正在使用键盘模式。")
            } else {
                problem = localized("请先完成本地键盘恢复，并检查应用数据目录。")
            }
            return
        }
        authorized = accessibility.granted
        guard authorized else {
            fail(localized("辅助功能权限已撤回。"))
            return
        }
        guard RemoteKeyboardProcessor.modifiersReleased() else {
            fail(localized("请松开修饰键后再启用转换。"))
            return
        }
        guard let processor = RemoteKeyboardProcessor(fault: { [weak self] in
            Task { @MainActor in
                guard let self, self.generation == current else { return }
                self.fail(localized("无法继续投递修饰键。转换已停止，请松开修饰键。"))
            }
        }) else {
            fail(localized("无法创建会话输入来源。"))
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
                self.fail(localized("系统未允许会话输入转换。请检查辅助功能权限。"))
            case .stoppedBySystem:
                self.fail(localized("系统已停止会话输入转换，请松开修饰键后重试。"))
            }
        })
    }

    func stop() {
        bypass()
        finishStop()
    }

    func bypass() {
        guard active else { return }
        generation &+= 1
        startup?.cancel()
        if let processor {
            processor.bypass()
            input.unregister(.keyboard)
        }
    }

    func finishStop() {
        if let processor {
            processor.releaseModifiers()
            self.processor = nil
        }
        if lease != nil {
            lease = nil
            releaseClaim()
        }
        state = .off
        problem = nil
    }

    func openPrivacySettings() {
        if !accessibility.openPrivacySettings() {
            problem = localized("请在「隐私与安全性 → 辅助功能」中检查授权。")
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

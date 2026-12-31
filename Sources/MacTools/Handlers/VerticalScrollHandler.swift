#if os(macOS)
import Combine
import Foundation
import MacToolsCore

@MainActor
final class VerticalScrollHandler: ObservableObject {
    @Published private(set) var settings = VerticalScrollSettings()
    @Published private(set) var authorized = false
    @Published private(set) var runtime: ModuleRuntime = .idle
    @Published private(set) var problem: String?
    private let accessibility = AccessibilityAdapter()
    private lazy var repository = SettingsFile.repository()
    private var loaded = false
    private var paused = false
    private var generation = 0
    private var tap: SessionInputTap?
    private var processor: VerticalScrollProcessor?

    var status: ModuleStatus {
        ModuleStatus(enabled: settings.enabled, authorized: authorized, runtime: runtime)
    }

    func refresh() {
        let previouslyAuthorized = authorized
        authorized = accessibility.granted
        guard load() else { return }
        synchronize(retry: !previouslyAuthorized && authorized)
    }

    func update(_ change: (inout VerticalScrollSettings) -> Void) {
        guard load(), let repository else { return }
        do {
            let saved = try repository.update { root in
                var value = root.verticalScroll ?? VerticalScrollSettings()
                change(&value)
                root.verticalScroll = value
            }
            let before = settings.enabled
            settings = saved.verticalScroll ?? VerticalScrollSettings()
            if before != settings.enabled { paused = false }
            problem = nil
            if tap == nil { runtime = .idle }
            authorized = accessibility.granted
            synchronize(retry: true)
        } catch {
            problem = "无法保存滚动规则。原设置已保留。"
        }
    }

    func pause() {
        stopTap()
        paused = true
        runtime = .paused
    }

    func resume() {
        paused = false
        authorized = accessibility.granted
        guard load() else { return }
        synchronize(retry: true)
    }

    func openPrivacySettings() {
        if !accessibility.openPrivacySettings() {
            problem = "无法打开系统设置，请在「隐私与安全性」中检查辅助功能。"
        }
    }

    private func load() -> Bool {
        if loaded { return true }
        do {
            guard let repository else { throw CocoaError(.fileNoSuchFile) }
            settings = try repository.read().verticalScroll ?? VerticalScrollSettings()
            loaded = true
            return true
        } catch {
            problem = "无法读取滚动设置。现有设置已保留。"
            runtime = .needsAttention
            return false
        }
    }

    private func synchronize(retry: Bool) {
        guard settings.enabled, authorized, !paused else {
            stopTap()
            runtime = paused ? .paused : .idle
            return
        }
        if let processor {
            processor.update(settings)
            return
        }
        if settings.mouse == .system && settings.trackpad == .system
            && (settings.mouseHorizontal ?? .system) == .system
            && (settings.trackpadHorizontal ?? .system) == .system
            && !settings.effectiveMouseStep.enabled && !settings.effectiveTrackpadStep.enabled {
            runtime = .idle
            return
        }
        guard retry || runtime != .needsAttention else { return }
        let processor = VerticalScrollProcessor(settings: settings)
        guard processor.senderAvailable else {
            problem = "系统未提供可用的滚动来源识别。滚动保持原样。"
            runtime = .needsAttention
            return
        }
        generation += 1
        let current = generation
        let tap = SessionInputTap(events: [.scrollWheel], transform: { type, event in
            processor.transform(type, event)
        }, report: { [weak self] result in
            Task { @MainActor in self?.receive(result, generation: current) }
        })
        self.tap = tap
        self.processor = processor
        runtime = .idle
        tap.start()
    }

    private func receive(_ result: SessionInputTap.Status, generation: Int) {
        guard generation == self.generation else { return }
        switch result {
        case .running:
            runtime = .running
            problem = nil
        case .unavailable, .stoppedBySystem:
            stopTap()
            authorized = accessibility.granted
            runtime = authorized ? .needsAttention : .idle
            problem = "系统滚动监听已停止。可检查权限后重试。"
        }
    }

    private func stopTap() {
        generation += 1
        tap?.stop()
        tap = nil
        processor = nil
    }
}
#endif

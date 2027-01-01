#if os(macOS)
import CoreGraphics
import Combine
import Foundation
import MacToolsCore

@MainActor
final class VerticalScrollHandler: ObservableObject {
    struct ApplicationSource: Equatable, Identifiable {
        let id: String
        let name: String
        let active: Bool
    }

    struct DeviceSource: Equatable, Identifiable {
        let id: String
        let name: String
        let kind: ScrollDeviceKind?
        let active: Bool
    }

    @Published private(set) var settings = VerticalScrollSettings()
    @Published private(set) var authorized = false
    @Published private(set) var runtime: ModuleRuntime = .idle
    @Published private(set) var problem: String?
    @Published private(set) var applicationSources: [ApplicationSource] = []
    @Published private(set) var deviceSources: [DeviceSource] = []
    private let input: SessionInputCoordinator
    private let accessibility = AccessibilityAdapter()
    private lazy var repository = SettingsFile.repository()
    private var loaded = false
    private var paused = false
    private var sleeping = false
    private var generation = 0
    private var processor: VerticalScrollProcessor?

    init(input: SessionInputCoordinator) { self.input = input }

    var status: ModuleStatus {
        ModuleStatus(enabled: settings.enabled, authorized: authorized, runtime: runtime)
    }

    func refresh() {
        let previouslyAuthorized = authorized
        authorized = accessibility.granted
        guard load() else { return }
        synchronize(retry: !previouslyAuthorized && authorized)
        processor?.recheckDevices()
    }

    func reloadAfterMigration() {
        if let snapshot = try? repository?.read() {
            let previous = settings.enabled
            settings = snapshot.verticalScroll ?? VerticalScrollSettings()
            loaded = true
            if previous != settings.enabled { paused = false }
        } else {
            loaded = false
        }
        refresh()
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
            if processor == nil { runtime = .idle }
            authorized = accessibility.granted
            synchronize(retry: true)
        } catch {
            problem = localized("无法保存滚动规则。原设置已保留。")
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

    func setSleeping(_ sleeping: Bool) {
        self.sleeping = sleeping
        refresh()
    }

    func setApplicationRule(_ rule: ScrollApplicationRule, for identifier: String) {
        var updated = settings
        guard updated.setApplicationRule(rule, for: identifier) else {
            problem = localized("无法保存此来源规则。最多可保留 16 条应用规则。")
            return
        }
        update { $0.applications = updated.applications }
    }

    func setDeviceRule(_ rule: ScrollDeviceRule, for identifier: String) {
        var updated = settings
        var prepared = rule
        prepared.reportedName = deviceSources.first { $0.id == identifier }?.name ?? prepared.reportedName
        guard updated.setDeviceRule(prepared, for: identifier) else {
            problem = localized("无法保存此设备的规则。最多可保留 16 条设备规则。")
            return
        }
        update { $0.devices = updated.devices }
    }

    func clearImportedApplicationRule(for identifier: String) {
        update { settings in
            settings.applicationVariants?[identifier] = nil
            if settings.applicationVariants?.isEmpty == true { settings.applicationVariants = nil }
        }
    }

    func clearImportedDeviceRule(for identifier: String) {
        update { settings in
            settings.deviceVariants?[identifier] = nil
            if settings.deviceVariants?.isEmpty == true { settings.deviceVariants = nil }
        }
    }

    func refreshDeviceSources() { processor?.recheckDevices() }

    func sourceName(of event: CGEvent) -> String? { processor?.sourceName(of: event) }

    func openPrivacySettings() {
        if !accessibility.openPrivacySettings() {
            problem = localized("无法打开系统设置，请在「隐私与安全性」中检查辅助功能。")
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
            problem = localized("无法读取滚动设置。现有设置已保留。")
            runtime = .needsAttention
            return false
        }
    }

    private func synchronize(retry: Bool) {
        guard settings.enabled, authorized, !paused, !sleeping else {
            stopTap()
            runtime = paused ? .paused : .idle
            return
        }
        if let processor {
            processor.update(settings)
            return
        }
        guard retry || runtime != .needsAttention else { return }
        generation += 1
        let current = generation
        let processor = VerticalScrollProcessor(
            settings: settings,
            applicationsChanged: { [weak self] observations in
                guard let self, current == self.generation else { return }
                self.updateSources(observations)
            },
            devicesChanged: { [weak self] observations in
                guard let self, current == self.generation else { return }
                self.updateDevices(observations)
            }
        )
        guard processor.senderAvailable else {
            problem = localized("系统未提供可用的滚动来源识别。滚动保持原样。")
            runtime = .needsAttention
            return
        }
        self.processor = processor
        runtime = .idle
        input.register(.scroll, events: [.scrollWheel], transform: { type, event in
            processor.transform(type, event)
            return true
        }, report: { [weak self] result in
            self?.receive(result, generation: current)
        })
    }

    private func receive(_ result: SessionInputCoordinator.Status, generation: Int) {
        guard generation == self.generation else { return }
        switch result {
        case .running:
            runtime = .running
            problem = nil
        case .unavailable, .stoppedBySystem:
            stopTap()
            authorized = accessibility.granted
            runtime = authorized ? .needsAttention : .idle
            problem = localized("系统滚动监听已停止。可检查权限后重试。")
        }
    }

    private func stopTap() {
        generation += 1
        if processor != nil { input.unregister(.scroll) }
        processor = nil
        updateSources([])
        updateDevices([])
    }

    private func updateSources(_ observations: [ScrollApplicationSources.Observation]) {
        var next = applicationSources.map { ApplicationSource(id: $0.id, name: $0.name, active: false) }
        for observation in observations {
            let row = ApplicationSource(id: observation.bundleIdentifier, name: observation.name, active: true)
            next.removeAll { $0.id == row.id }
            next.insert(row, at: 0)
        }
        let limited = Array(next.prefix(16))
        if applicationSources != limited { applicationSources = limited }
    }

    private func updateDevices(_ observations: [VerticalScrollProcessor.DeviceObservation]) {
        var next = deviceSources.map { DeviceSource(id: $0.id, name: $0.name, kind: $0.kind, active: false) }
        for observation in observations {
            let row = DeviceSource(id: observation.identifier, name: observation.name, kind: observation.kind, active: true)
            next.removeAll { $0.id == row.id }
            next.insert(row, at: 0)
        }
        let limited = Array(next.prefix(16))
        if deviceSources != limited { deviceSources = limited }
    }
}
#endif

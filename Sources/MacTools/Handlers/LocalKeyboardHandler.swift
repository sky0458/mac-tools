#if os(macOS)
import Combine
import Dispatch
import Foundation
import HIDScrollDevices
import KeyboardMappingRules
import MacToolsCore

/// Coordinates discovery and a recoverable mapping for the explicitly selected keyboard.
@MainActor
final class LocalKeyboardHandler: ObservableObject {
    enum MappingState: Equatable {
        case ready
        case applying
        case active(String)
        case restoring
        case needsRecovery(String?)
    }

    @Published private(set) var selection = LocalKeyboardSelection()
    @Published private(set) var authorized = false
    @Published private(set) var refreshing = false
    @Published private(set) var problem: String?
    @Published private(set) var mappingMessage: String?
    @Published private(set) var mappingState: MappingState = .ready
    @Published private(set) var remoteKeyboardActive = false
    @Published private(set) var swapLeft = true
    @Published private(set) var swapRight = false
    private let keyboard = KeyboardHIDAdapter()
    private let worker = LocalKeyboardMappingWorker()
    private var visible = false
    private var sleeping = false
    private var refreshTask: Task<Void, Never>?
    private var operation: Task<Bool, Never>?
    private var operationID: UUID?
    private var serviceRemovals: HIDServiceRemovals?
    private var observedService: UInt64?
    private var removedService: UInt64?
    private var legacyRecoveryRequired = false

    var canApply: Bool {
        mappingState == .ready && authorized && !refreshing && !sleeping
            && !remoteKeyboardActive && !legacyRecoveryRequired && selection.selected != nil && (swapLeft || swapRight)
    }

    var canRestore: Bool {
        switch mappingState {
        case .active, .needsRecovery: true
        default: false
        }
    }

    var hasMappingWork: Bool { mappingState != .ready }

    func updatePreferences(_ settings: KeyboardPreferences) {
        swapLeft = settings.swapLeft
        swapRight = settings.swapRight
        legacyRecoveryRequired = settings.requiresLegacyRecovery == true
    }

    func clearSelectionAfterImport() { selection.select(nil) }

    func reserveForRemoteKeyboard() async throws -> ExclusiveFileLease {
        guard mappingState == .ready, !remoteKeyboardActive, !legacyRecoveryRequired else {
            throw LocalKeyboardMapping.Failure.recoveryPending
        }
        remoteKeyboardActive = true
        do {
            return try await worker.reserveRemoteMode()
        } catch {
            remoteKeyboardActive = false
            throw error
        }
    }

    func releaseRemoteKeyboard() { remoteKeyboardActive = false }

    func setVisible(_ visible: Bool) {
        self.visible = visible
        if visible { refresh() }
        else { cancelRefresh() }
    }

    func setSleeping(_ sleeping: Bool) {
        self.sleeping = sleeping
        if sleeping {
            cancelRefresh()
            selection.replace(with: [])
            if hasMappingWork { restore() }
        } else {
            refresh()
            if case .needsRecovery = mappingState { restore() }
        }
    }

    func onActivate() {
        if keyboard.authorized {
            refresh()
        } else if authorized {
            authorized = false
            cancelRefresh()
            selection.replace(with: [])
            switch mappingState {
            case .applying, .active: restore()
            default: break
            }
        }
    }

    func refresh() {
        guard visible, !sleeping else { return }
        authorized = keyboard.authorized
        guard authorized else {
            cancelRefresh()
            selection.replace(with: [])
            return
        }
        guard refreshTask == nil else { return }
        problem = nil
        refreshing = true
        let inspectedService = observedService
        refreshTask = Task { [weak self, keyboard] in
            let result = await Task.detached(priority: .userInitiated) {
                let devices = try keyboard.devices()
                let present = try inspectedService.map { service in
                    if devices.contains(where: { $0.id == service }) { return true }
                    return try keyboard.currentDevice(service) != nil
                }
                return (devices, present)
            }.result
            guard let self, !Task.isCancelled else { return }
            self.refreshing = false
            self.refreshTask = nil
            self.authorized = keyboard.authorized
            guard self.authorized else {
                self.selection.replace(with: [])
                return
            }
            switch result {
            case .success(let (devices, present)):
                self.selection.replace(with: devices)
                if present == false, self.observedService == inspectedService {
                    self.noteUnconfirmedDevice()
                }
            case .failure:
                self.selection.replace(with: [])
                self.problem = localized("无法读取外接键盘。请检查连接和输入监控权限。")
                self.noteUnconfirmedDevice()
            }
        }
    }

    func select(_ id: UInt64?) {
        guard mappingState == .ready, !refreshing, keyboard.authorized else {
            refresh()
            return
        }
        selection.select(id)
    }

    func apply() {
        guard canApply, let device = selection.selected else { return }
        let sides = MappingSides(left: swapLeft, right: swapRight)
        observeRemoval(of: device.id)
        mappingState = .applying
        mappingMessage = nil
        let id = UUID()
        operationID = id
        operation = Task { [weak self, worker] in
            do {
                let record = try await worker.apply(sides, to: device)
                guard let self, self.operationID == id else { return false }
                self.complete(.active(record.device.name))
                return true
            } catch {
                await self?.finishFailedOperation(id, error: error)
                return false
            }
        }
    }

    func restore() {
        _ = beginRecovery()
    }

    func beginRecovery() -> Task<Bool, Never> {
        if mappingState == .restoring, let operation { return operation }
        let prior = operation
        prior?.cancel()
        let id = UUID()
        operationID = id
        mappingState = .restoring
        mappingMessage = nil
        let task = Task { [weak self] in
            _ = await prior?.value
            guard let self, self.operationID == id else { return false }
            do {
                let result = try await self.recoverWithAvailableEvidence()
                guard self.operationID == id else { return false }
                self.completeRecovery(result)
                return true
            } catch {
                await self.finishFailedOperation(id, error: error)
                return false
            }
        }
        operation = task
        return task
    }

    func requestPermission() {
        keyboard.requestAccess()
        refresh()
    }

    func openPrivacySettings() {
        if !keyboard.openPrivacySettings() {
            problem = localized("请在「隐私与安全性 → 输入监控」中检查授权。")
        }
    }

    private func cancelRefresh() {
        refreshTask?.cancel()
        refreshTask = nil
        refreshing = false
    }

    private func complete(_ state: MappingState, message: String? = nil) {
        operation = nil
        operationID = nil
        mappingState = state
        mappingMessage = message
        if state == .ready {
            serviceRemovals = nil
            observedService = nil
            removedService = nil
        }
    }

    private func finishFailedOperation(_ id: UUID, error: any Error) async {
        do {
            let record = try await worker.pending()
            guard operationID == id else { return }
            if let record {
                observeRemoval(of: record.device.id)
                complete(.needsRecovery(record.device.name), message: Self.text(for: error))
            } else {
                complete(.ready, message: Self.text(for: error))
            }
        } catch {
            guard operationID == id else { return }
            complete(.needsRecovery(nil), message: Self.text(for: error))
        }
    }

    private func recoverWithAvailableEvidence() async throws -> LocalKeyboardMapping.Recovery {
        let evidence = removedService
        do {
            return try await worker.recover(removedService: evidence)
        } catch {
            guard removedService != evidence else { throw error }
            return try await worker.recover(removedService: removedService)
        }
    }

    private func observeRemoval(of service: UInt64) {
        guard observedService != service else { return }
        observedService = service
        removedService = nil
        let queue = DispatchQueue(label: "MacTools Keyboard Service Removals", qos: .utility)
        serviceRemovals = HIDServiceRemovals(queue: queue) { [weak self] identifiers in
            guard identifiers.contains(service) else { return }
            Task { @MainActor [weak self] in
                guard let self, self.observedService == service, self.removedService != service else { return }
                self.removedService = service
                self.restore()
            }
        }
    }

    private func completeRecovery(_ result: LocalKeyboardMapping.Recovery) {
        let message: String? = switch result {
        case .nothingPending: nil
        case .alreadyRestored, .restored: localized("原始映射已确认恢复。")
        case .removedServiceArchived: localized("系统已移除原键盘服务，恢复记录已归档。")
        case .previousBootArchived: localized("上次启动的恢复记录已归档。")
        }
        if result == .removedServiceArchived {
            cancelRefresh()
            selection.replace(with: [])
            refresh()
        }
        complete(.ready, message: message)
    }

    private func noteUnconfirmedDevice() {
        guard case .active(let name) = mappingState else { return }
        mappingState = .needsRecovery(name)
        mappingMessage = localized("暂时无法确认原键盘服务，恢复记录已保留。")
    }

    private static func text(for error: any Error) -> String {
        if error is LocalKeyboardMappingWorker.Failure || error is ExclusiveFileLease.Failure {
            return localized("恢复文件暂时不可用。请检查是否有另一个桌面工具箱实例。")
        }
        return switch error as? LocalKeyboardMapping.Failure {
        case .deviceUnavailable: localized("无法确认原外接键盘。请检查连接及输入监控权限。")
        case .differentBoot: localized("恢复记录属于其他启动会话。请核验原设备的系统映射。")
        case .modifiersHeld: localized("请松开 Command、Option、Control 和 Shift，再重试。")
        case .mappingChanged: localized("检测到其他映射改动，恢复记录已保留。")
        case .verificationFailed: localized("无法确认写入结果，恢复记录已保留。")
        case .invalidOrUnchangedMapping: localized("当前映射已符合选择，或系统映射数据无法使用。")
        case .recoveryPending: localized("请先恢复未完成的键盘映射。")
        case .invalidRecord: localized("恢复记录无法验证，请保留记录以供排查。")
        case nil: localized("键盘操作未完成。请检查权限、连接及恢复状态。")
        }
    }
}
#endif

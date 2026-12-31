#if os(macOS)
import Combine
import Foundation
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
    @Published var swapLeft = true
    @Published var swapRight = false
    private let keyboard = KeyboardHIDAdapter()
    private let worker = LocalKeyboardMappingWorker()
    private var visible = false
    private var sleeping = false
    private var refreshTask: Task<Void, Never>?
    private var operation: Task<Bool, Never>?
    private var operationID: UUID?

    var canApply: Bool {
        mappingState == .ready && authorized && !refreshing && !sleeping
            && selection.selected != nil && (swapLeft || swapRight)
    }

    var canRestore: Bool {
        switch mappingState {
        case .active, .needsRecovery: true
        default: false
        }
    }

    var hasMappingWork: Bool { mappingState != .ready }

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
        refreshTask = Task { [weak self, keyboard] in
            let result = await Task.detached(priority: .userInitiated) { try keyboard.devices() }.result
            guard let self, !Task.isCancelled else { return }
            self.refreshing = false
            self.refreshTask = nil
            self.authorized = keyboard.authorized
            guard self.authorized else {
                self.selection.replace(with: [])
                return
            }
            switch result {
            case .success(let devices):
                self.selection.replace(with: devices)
            case .failure:
                self.selection.replace(with: [])
                self.problem = "无法读取外接键盘。请检查连接和输入监控权限。"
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
                let retained = await Self.currentRecovery(worker)
                guard let self, self.operationID == id else { return false }
                self.complete(retained, message: Self.text(for: error))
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
        let task = Task { [weak self, worker] in
            _ = await prior?.value
            do {
                let result = try await worker.recover()
                guard let self, self.operationID == id else { return false }
                self.complete(.ready, message: result == .nothingPending ? nil : "原始映射已确认恢复。")
                return true
            } catch {
                let retained = await Self.currentRecovery(worker)
                guard let self, self.operationID == id else { return false }
                self.complete(retained, message: Self.text(for: error))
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
            problem = "请在「隐私与安全性 → 输入监控」中检查授权。"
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
    }

    private static func currentRecovery(_ worker: LocalKeyboardMappingWorker) async -> MappingState {
        do {
            let record = try await worker.pending()
            return if let record { .needsRecovery(record.device.name) } else { .ready }
        } catch {
            return .needsRecovery(nil)
        }
    }

    private static func text(for error: any Error) -> String {
        if error is LocalKeyboardMappingWorker.Failure {
            return "恢复文件暂时不可用。请检查是否有另一个桌面工具箱实例。"
        }
        return switch error as? LocalKeyboardMapping.Failure {
        case .deviceUnavailable: "无法确认原外接键盘。请检查连接及输入监控权限。"
        case .differentBoot: "恢复记录属于其他启动会话。请核验原设备的系统映射。"
        case .modifiersHeld: "请松开 Command、Option、Control 和 Shift，再重试。"
        case .mappingChanged: "检测到其他映射改动，恢复记录已保留。"
        case .verificationFailed: "无法确认写入结果，恢复记录已保留。"
        case .invalidOrUnchangedMapping: "当前映射已符合选择，或系统映射数据无法使用。"
        case .recoveryPending: "请先恢复未完成的键盘映射。"
        case .invalidRecord: "恢复记录无法验证，请保留记录以供排查。"
        case nil: "键盘操作未完成。请检查权限、连接及恢复状态。"
        }
    }
}
#endif

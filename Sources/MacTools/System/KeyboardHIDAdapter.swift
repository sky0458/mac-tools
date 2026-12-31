#if os(macOS)
import AppKit
import CoreGraphics
import KeyboardHIDBridge
import KeyboardMappingRules
import MacToolsCore

struct KeyboardHIDAdapter: LocalKeyboardMappingHardware, Sendable {
    private enum Failure: Error {
        case inventoryUnavailable
    }

    var authorized: Bool { MKInputMonitoringGranted() }

    func requestAccess() { _ = MKRequestInputMonitoring() }

    func devices() throws -> [LocalKeyboardDevice] {
        try autoreleasepool {
            guard let data = MKExternalKeyboardsJSON() else { throw Failure.inventoryUnavailable }
            return try JSONDecoder().decode([LocalKeyboardDevice].self, from: data)
        }
    }

    func bootSession() throws -> String {
        guard let value = MKBootID() else { throw LocalKeyboardMapping.Failure.differentBoot }
        return value
    }

    func currentDevice(_ service: UInt64) throws -> LocalKeyboardDevice? {
        try autoreleasepool {
            guard let data = MKExactExternalKeyboardJSON(service) else { return nil }
            return try JSONDecoder().decode(LocalKeyboardDevice.self, from: data)
        }
    }

    func mapping(for device: LocalKeyboardDevice) throws -> [MappingRow] {
        try autoreleasepool {
            guard let data = MKReadExactMappingJSON(device.id, device.name, device.transport.rawValue),
                  try currentDevice(device.id) == device else { throw LocalKeyboardMapping.Failure.deviceUnavailable }
            return try JSONDecoder().decode([MappingRow].self, from: data)
        }
    }

    func replace(_ expected: [MappingRow], with mapping: [MappingRow], for device: LocalKeyboardDevice, boot: String) throws {
        try autoreleasepool {
            let encoder = JSONEncoder()
            let before = try encoder.encode(expected)
            let after = try encoder.encode(mapping)
            guard modifiersReleased() else { throw LocalKeyboardMapping.Failure.modifiersHeld }
            guard MKReplaceExactMappingJSON(device.id, boot, device.name, device.transport.rawValue, before, after)
            else { throw LocalKeyboardMapping.Failure.verificationFailed }
        }
    }

    func modifiersReleased() -> Bool {
        let relevant: CGEventFlags = [.maskCommand, .maskAlternate, .maskControl, .maskShift]
        return CGEventSource.flagsState(.combinedSessionState).intersection(relevant).isEmpty
    }

    @MainActor
    func openPrivacySettings() -> Bool {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")
        else { return false }
        return NSWorkspace.shared.open(url)
    }
}
#endif

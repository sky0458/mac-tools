import Foundation

/// One eligible external keyboard service from a system inventory.
public struct LocalKeyboardDevice: Codable, Equatable, Sendable, Identifiable {
    public enum Transport: String, Codable, Hashable, Sendable {
        case usb = "USB"
        case bluetooth = "Bluetooth"
    }

    public let id: UInt64
    public let name: String
    public let transport: Transport

    public init?(id: UInt64, name: String, transport: Transport) {
        guard id > 0, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        self.id = id
        self.name = name
        self.transport = transport
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, transport
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        guard let device = try Self(
            id: values.decode(UInt64.self, forKey: .id),
            name: values.decode(String.self, forKey: .name),
            transport: values.decode(Transport.self, forKey: .transport)
        ) else {
            throw DecodingError.dataCorrupted(.init(
                codingPath: values.codingPath, debugDescription: "A keyboard requires a positive service ID and a name."
            ))
        }
        self = device
    }
}

/// A transient, read-only selection from the latest unambiguous inventory.
public struct LocalKeyboardSelection: Equatable, Sendable {
    private struct Label: Hashable {
        let name: String
        let transport: LocalKeyboardDevice.Transport

        init(_ device: LocalKeyboardDevice) {
            name = device.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            transport = device.transport
        }
    }

    public private(set) var devices: [LocalKeyboardDevice] = []
    public private(set) var selected: LocalKeyboardDevice?

    public init() {}

    /// Keeps the original selection only when it exactly matches one eligible service.
    public mutating func replace(with inventory: [LocalKeyboardDevice]) {
        var identifiers: [UInt64: Int] = [:]
        var labels: [Label: Int] = [:]
        for device in inventory {
            identifiers[device.id, default: 0] += 1
            labels[Label(device), default: 0] += 1
        }
        devices = inventory.filter { identifiers[$0.id] == 1 && labels[Label($0)] == 1 }
        if let selected, !devices.contains(selected) {
            self.selected = nil
        }
    }

    /// Clears the choice for an unknown service or an explicit deselection.
    public mutating func select(_ id: UInt64?) {
        selected = id.flatMap { id in devices.first { $0.id == id } }
    }
}

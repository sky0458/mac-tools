#if os(macOS)
import CoreGraphics
import Darwin
import Foundation
import IOKit

public enum HIDScrollKind: Sendable {
    case trackpad
    case mouse
    case unknown
}

/// The system may omit the backing HID event. Resolve the sender outside the event callback.
public struct HIDScrollDevices {
    fileprivate typealias EventCopy = @convention(c) (UnsafeRawPointer) -> UnsafeMutableRawPointer?
    fileprivate typealias SenderID = @convention(c) (UnsafeRawPointer) -> UInt64
    fileprivate typealias ReadValue = @convention(c) (UnsafeRawPointer, UInt32) -> Double
    fileprivate typealias WriteValue = @convention(c) (UnsafeRawPointer, UInt32, Double) -> Void

    private let copyEvent: EventCopy?
    private let readSender: SenderID?
    private let readValue: ReadValue?
    private let writeValue: WriteValue?

    public init() {
        let libraries = UnsafeMutableRawPointer(bitPattern: -2)
        copyEvent = dlsym(libraries, "CGEventCopyIOHIDEvent").map { unsafeBitCast($0, to: EventCopy.self) }
        readSender = dlsym(libraries, "IOHIDEventGetSenderID").map { unsafeBitCast($0, to: SenderID.self) }
        readValue = dlsym(libraries, "IOHIDEventGetFloatValue").map { unsafeBitCast($0, to: ReadValue.self) }
        writeValue = dlsym(libraries, "IOHIDEventSetFloatValue").map { unsafeBitCast($0, to: WriteValue.self) }
    }

    public var senderAvailable: Bool { copyEvent != nil && readSender != nil }

    /// Keeps the borrowed view of the HID event valid for the duration of `body`.
    public func withEvent<T>(_ event: CGEvent, _ body: (Event) -> T) -> T? {
        guard let copyEvent, let readSender,
              let handle = copyEvent(Unmanaged.passUnretained(event).toOpaque()) else { return nil }
        defer { Unmanaged<AnyObject>.fromOpaque(handle).release() }
        let sender = readSender(handle)
        return body(Event(handle: handle, sender: sender, readValue: readValue, writeValue: writeValue))
    }

    /// This view is valid only inside the scope of `withEvent`.
    public struct Event {
        public enum Axis {
            case horizontal
            case vertical

            fileprivate var field: UInt32 { self == .horizontal ? 0x60000 : 0x60001 }
        }

        fileprivate let handle: UnsafeMutableRawPointer
        public let sender: UInt64
        fileprivate let readValue: ReadValue?
        fileprivate let writeValue: WriteValue?

        public func delta(for axis: Axis) -> Double? {
            guard writeValue != nil else { return nil }
            return readValue?(handle, axis.field)
        }

        public func setDelta(_ value: Double, for axis: Axis) {
            writeValue?(handle, axis.field, value)
        }
    }

    /// Returns an unknown source if the real service cannot be verified.
    public static func kind(of sender: UInt64) -> HIDScrollKind {
        guard sender != 0, let matching = IORegistryEntryIDMatching(sender) else { return .unknown }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        guard service != 0 else { return .unknown }
        defer { IOObjectRelease(service) }

        let acceleration = property("HIDScrollAccelerationType", of: service) as? String
        let page = (property("PrimaryUsagePage", of: service) as? NSNumber)?.intValue
        let usage = (property("PrimaryUsage", of: service) as? NSNumber)?.intValue
        if acceleration == "HIDTrackpadScrollAcceleration"
            || (page == 0x0d && usage == 0x05)
            || conformsToTrackpadDriver(service) { return .trackpad }
        if acceleration == "HIDMouseScrollAcceleration" || (page == 0x01 && usage == 0x02) { return .mouse }
        return .unknown
    }

    private static func property(_ key: String, of service: io_service_t) -> AnyObject? {
        IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }

    private static func conformsToTrackpadDriver(_ service: io_service_t) -> Bool {
        let driver = "AppleMultitouchTrackpadHIDEventDriver"
        if IOObjectConformsTo(service, driver) != 0 { return true }
        var parent: io_registry_entry_t = 0
        guard IORegistryEntryGetParentEntry(service, "IOService", &parent) == KERN_SUCCESS else { return false }
        defer { IOObjectRelease(parent) }
        return IOObjectConformsTo(parent, driver) != 0
    }
}
#endif

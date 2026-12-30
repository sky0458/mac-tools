#if os(macOS)
import CoreGraphics
import Darwin
import Foundation
import IOKit
import ScrollProbeRules

/// IOKit registry lookups run after sampling. The two sender symbols are optional SPI.
struct ScrollHIDReader {
    private typealias EventCopy = @convention(c) (UnsafeRawPointer) -> UnsafeMutableRawPointer?
    private typealias SenderID = @convention(c) (UnsafeRawPointer) -> UInt64

    private let copyEvent: EventCopy?
    private let readSender: SenderID?

    init() {
        let allLoadedLibraries = UnsafeMutableRawPointer(bitPattern: -2)
        if let symbol = dlsym(allLoadedLibraries, "CGEventCopyIOHIDEvent") {
            copyEvent = unsafeBitCast(symbol, to: EventCopy.self)
        } else {
            copyEvent = nil
        }
        if let symbol = dlsym(allLoadedLibraries, "IOHIDEventGetSenderID") {
            readSender = unsafeBitCast(symbol, to: SenderID.self)
        } else {
            readSender = nil
        }
    }

    var senderAvailable: Bool { copyEvent != nil && readSender != nil }

    func sender(of event: CGEvent) -> UInt64 {
        guard let copyEvent, let readSender,
              let hidEvent = copyEvent(Unmanaged.passUnretained(event).toOpaque()) else { return 0 }
        defer { Unmanaged<AnyObject>.fromOpaque(hidEvent).release() }
        return readSender(hidEvent)
    }

    func origin(of sender: UInt64) -> ScrollOrigin {
        guard let matching = IORegistryEntryIDMatching(sender) else { return .unknown }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        guard service != 0 else { return .unknown }
        defer { IOObjectRelease(service) }

        let acceleration = property("HIDScrollAccelerationType", of: service) as? String
        let page = (property("PrimaryUsagePage", of: service) as? NSNumber)?.intValue
        let usage = (property("PrimaryUsage", of: service) as? NSNumber)?.intValue
        let trackpad = acceleration == "HIDTrackpadScrollAcceleration"
            || (page == 0x0d && usage == 0x05)
            || conformsToTrackpadDriver(service)
        let mouse = acceleration == "HIDMouseScrollAcceleration" || (page == 0x01 && usage == 0x02)
        return .classify(trackpadEvidence: trackpad, mouseEvidence: mouse)
    }

    private func property(_ key: String, of service: io_service_t) -> AnyObject? {
        IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }

    private func conformsToTrackpadDriver(_ service: io_service_t) -> Bool {
        let driver = "AppleMultitouchTrackpadHIDEventDriver"
        if IOObjectConformsTo(service, driver) != 0 { return true }
        var parent: io_registry_entry_t = 0
        guard IORegistryEntryGetParentEntry(service, "IOService", &parent) == KERN_SUCCESS else { return false }
        defer { IOObjectRelease(parent) }
        return IOObjectConformsTo(parent, driver) != 0
    }
}
#endif

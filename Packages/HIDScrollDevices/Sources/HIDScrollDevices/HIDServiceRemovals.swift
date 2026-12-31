#if os(macOS)
import Dispatch
import IOKit

/// Reports the registry identifiers of terminated HID event services.
public final class HIDServiceRemovals {
    private final class Callback: Sendable {
        let run: @Sendable ([UInt64]) -> Void
        init(_ run: @escaping @Sendable ([UInt64]) -> Void) { self.run = run }
    }

    private let port: IONotificationPortRef
    private let iterator: io_iterator_t
    private let queue: DispatchQueue
    private let callback: Callback

    public init?(queue: DispatchQueue, onRemoval: @escaping @Sendable ([UInt64]) -> Void) {
        guard let matching = IOServiceMatching("IOHIDEventService"),
              let port = IONotificationPortCreate(kIOMainPortDefault) else { return nil }
        let callback = Callback(onRemoval)
        var iterator: io_iterator_t = 0
        let result = IOServiceAddMatchingNotification(
            port, kIOTerminatedNotification, matching, { context, iterator in
                if let removed = HIDServiceRemovals.drain(iterator), let context {
                    Unmanaged<Callback>.fromOpaque(context).takeUnretainedValue().run(removed)
                }
            }, Unmanaged.passUnretained(callback).toOpaque(), &iterator
        )
        guard result == KERN_SUCCESS else {
            IONotificationPortDestroy(port)
            return nil
        }
        self.port = port
        self.iterator = iterator
        self.queue = queue
        self.callback = callback
        _ = Self.drain(iterator)
        IONotificationPortSetDispatchQueue(port, queue)
    }

    deinit {
        IONotificationPortDestroy(port)
        // Keep the iterator and context alive for work already submitted to the serial notification queue.
        queue.async { [callback, iterator] in
            IOObjectRelease(iterator)
            withExtendedLifetime(callback) {}
        }
    }

    /// An empty result still indicates that a service disappeared without a readable identifier.
    private static func drain(_ iterator: io_iterator_t) -> [UInt64]? {
        var service = IOIteratorNext(iterator)
        guard service != 0 else { return nil }
        var removed: [UInt64] = []
        while service != 0 {
            var identifier: UInt64 = 0
            if IORegistryEntryGetRegistryEntryID(service, &identifier) == KERN_SUCCESS, identifier != 0 {
                removed.append(identifier)
            }
            IOObjectRelease(service)
            service = IOIteratorNext(iterator)
        }
        return removed
    }
}
#endif

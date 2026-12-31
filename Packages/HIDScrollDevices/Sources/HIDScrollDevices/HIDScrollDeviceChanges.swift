#if os(macOS)
import Dispatch
import IOKit

/// Rechecks known sender IDs when a local HID service is removed.
public final class HIDScrollDeviceChanges {
    private final class Callback: Sendable {
        let run: @Sendable () -> Void
        init(_ run: @escaping @Sendable () -> Void) { self.run = run }
    }

    private let port: IONotificationPortRef
    private let iterator: io_iterator_t
    private let queue: DispatchQueue
    private let callback: Callback

    public init?(queue: DispatchQueue, onChange: @escaping @Sendable () -> Void) {
        guard let matching = IOServiceMatching("IOHIDEventService"),
              let port = IONotificationPortCreate(kIOMainPortDefault) else { return nil }
        let callback = Callback(onChange)
        var iterator: io_iterator_t = 0
        let result = IOServiceAddMatchingNotification(
            port, kIOTerminatedNotification, matching, { context, iterator in
                if HIDScrollDeviceChanges.drain(iterator), let context {
                    Unmanaged<Callback>.fromOpaque(context).takeUnretainedValue().run()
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

    private static func drain(_ iterator: io_iterator_t) -> Bool {
        var service = IOIteratorNext(iterator)
        let found = service != 0
        while service != 0 {
            IOObjectRelease(service)
            service = IOIteratorNext(iterator)
        }
        return found
    }
}
#endif

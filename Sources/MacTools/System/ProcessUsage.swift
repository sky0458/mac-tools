#if os(macOS)
import Darwin

/// A one-time snapshot of this process's physical footprint and total CPU time.
struct ProcessUsage {
    let footprintBytes: UInt64?
    let cpuSeconds: Double?

    static func sample() -> Self {
        var info = task_vm_info_data_t()
        let capacity = MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size
        var size = mach_msg_type_number_t(capacity)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: capacity) { words in
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), words, &size)
            }
        }

        var usage = rusage()
        let cpu: Double? = if getrusage(RUSAGE_SELF, &usage) == 0 {
            Double(usage.ru_utime.tv_sec) + Double(usage.ru_stime.tv_sec)
                + (Double(usage.ru_utime.tv_usec) + Double(usage.ru_stime.tv_usec)) / 1_000_000
        } else {
            nil
        }
        return Self(footprintBytes: result == KERN_SUCCESS ? info.phys_footprint : nil, cpuSeconds: cpu)
    }
}
#endif

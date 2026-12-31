#if os(macOS)
import AppKit
import MacToolsCore

/// Resolves event-source PIDs outside the tap and ties each cached rule to a monitored process lifetime.
final class ScrollApplicationSources: @unchecked Sendable {
    struct Observation: Equatable, Sendable {
        let bundleIdentifier: String
        let name: String
    }

    struct Adjustment {
        let verticalReverse: Bool
        let horizontalReverse: Bool
        let step: DiscreteScrollStep?
    }

    private struct Slot {
        var pid: Int32 = 0
        var ticket: UInt64 = 0
        var pending = false
        var observation: Observation?
        var monitor: (any DispatchSourceProcess)?
        var readyAt: UInt64 = 0
        var lastAttempt: UInt64 = 0
        var rule: ScrollApplicationRule?
        var variants: ScrollSourceVariants<ScrollApplicationRule>?
        var verticalGesture = ScrollGesture()
        var horizontalGesture = ScrollGesture()
    }

    private let lock = NSLock()
    private let resolved: @MainActor @Sendable ([Observation]) -> Void
    private let resolver = DispatchSource.makeUserDataAddSource(queue: .main)
    private var slots = Array(repeating: Slot(), count: 16)
    private var rules: [String: ScrollApplicationRule]
    private var variants: [String: ScrollSourceVariants<ScrollApplicationRule>]
    private var nextTicket: UInt64 = 0
    private var lastEnqueue: UInt64 = 0

    init(settings: VerticalScrollSettings, resolved: @escaping @MainActor @Sendable ([Observation]) -> Void) {
        rules = settings.applications ?? [:]
        variants = settings.applicationVariants ?? [:]
        self.resolved = resolved
        resolver.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.resolvePending() }
        }
        resolver.resume()
    }

    deinit {
        resolver.cancel()
        for slot in slots { slot.monitor?.cancel() }
    }

    func update(_ settings: VerticalScrollSettings) {
        lock.withLock {
            rules = settings.applications ?? [:]
            variants = settings.applicationVariants ?? [:]
            for index in slots.indices {
                if let id = slots[index].observation?.bundleIdentifier {
                    slots[index].rule = rules[id]
                    slots[index].variants = variants[id]
                }
            }
        }
    }

    func adjustment(pid: Int32, timestamp: UInt64, phase: ScrollGesture.Phase, continuous: Bool) -> Adjustment? {
        guard pid > 0, timestamp != 0, lock.try() else { return nil }
        defer { lock.unlock() }
        guard let index = slotIndex(for: pid, timestamp: timestamp) else { return nil }
        let ready = slots[index].observation != nil && timestamp >= slots[index].readyAt
        let rule = ready ? slots[index].variants?[continuous] ?? slots[index].rule : nil
        let verticalReverse = slots[index].verticalGesture.shouldReverse(
            phase: phase, proposed: rule?.vertical.reverses == true
        )
        let horizontalReverse = slots[index].horizontalGesture.shouldReverse(
            phase: phase, proposed: rule?.effectiveHorizontal.reverses == true
        )
        guard ready else { return nil }
        return Adjustment(verticalReverse: verticalReverse, horizontalReverse: horizontalReverse, step: rule?.step)
    }

    func name(of pid: Int32, timestamp: UInt64, continuous: Bool) -> String? {
        lock.withLock {
            guard let slot = slots.first(where: { $0.pid == pid && timestamp >= $0.readyAt }) else { return nil }
            return slot.variants?[continuous]?.alias ?? slot.rule?.alias ?? slot.observation?.name
        }
    }

    private func slotIndex(for pid: Int32, timestamp: UInt64) -> Int? {
        let canEnqueue = timestamp > lastEnqueue && timestamp - lastEnqueue >= 125_000_000
        if let index = slots.firstIndex(where: { $0.pid == pid }) {
            let slot = slots[index]
            if canEnqueue, slot.observation == nil, !slot.pending, timestamp > slot.lastAttempt,
               timestamp - slot.lastAttempt >= 2_000_000_000 {
                // Preserve an earlier pass-through decision if identity is established mid-gesture.
                enqueue(index, pid: pid, timestamp: timestamp)
            }
            return index
        }
        let index = slots.firstIndex(where: { $0.pid == 0 })
            ?? slots.firstIndex(where: { !$0.pending && $0.observation == nil })
        guard let index, canEnqueue else { return nil }
        slots[index] = Slot()
        enqueue(index, pid: pid, timestamp: timestamp)
        return index
    }

    private func enqueue(_ index: Int, pid: Int32, timestamp: UInt64) {
        lastEnqueue = timestamp
        nextTicket &+= 1
        slots[index].pid = pid
        slots[index].ticket = nextTicket
        slots[index].lastAttempt = timestamp
        slots[index].pending = true
        resolver.add(data: 1)
    }

    @MainActor
    private func resolvePending() {
        let pending = lock.withLock { slots.filter(\.pending).map { ($0.pid, $0.ticket) } }
        for (pid, ticket) in pending {
            guard let process = NSRunningApplication(processIdentifier: pid),
                  !process.isTerminated, let launch = process.launchDate,
                  let bundleIdentifier = process.bundleIdentifier, !bundleIdentifier.isEmpty,
                  process.bundleURL != nil else {
                discardPending(pid: pid, ticket: ticket)
                continue
            }
            let monitor = DispatchSource.makeProcessSource(
                identifier: pid, eventMask: [.exit, .exec], queue: .global(qos: .userInitiated)
            )
            monitor.setEventHandler { [weak self] in self?.invalidate(pid: pid, ticket: ticket) }
            monitor.resume()
            guard let current = NSRunningApplication(processIdentifier: pid),
                  !current.isTerminated, current.launchDate == launch,
                  current.bundleIdentifier == bundleIdentifier, current.bundleURL == process.bundleURL else {
                monitor.cancel()
                discardPending(pid: pid, ticket: ticket)
                continue
            }
            let observation = Observation(bundleIdentifier: bundleIdentifier, name: current.localizedName ?? bundleIdentifier)
            let published = lock.withLock {
                guard let index = slots.firstIndex(where: { $0.pid == pid && $0.ticket == ticket }) else { return false }
                slots[index].observation = observation
                slots[index].readyAt = DispatchTime.now().uptimeNanoseconds
                slots[index].monitor = monitor
                slots[index].rule = rules[bundleIdentifier]
                slots[index].variants = variants[bundleIdentifier]
                slots[index].pending = false
                return true
            }
            if !published { monitor.cancel() }
        }
        publish()
    }

    private func discardPending(pid: Int32, ticket: UInt64) {
        lock.withLock {
            if let index = slots.firstIndex(where: { $0.pid == pid && $0.ticket == ticket }) {
                slots[index].pending = false
            }
        }
    }

    private func invalidate(pid: Int32, ticket: UInt64) {
        let removed = lock.withLock {
            guard let index = slots.firstIndex(where: { $0.pid == pid && $0.ticket == ticket }) else { return false }
            slots[index].monitor?.cancel()
            slots[index] = Slot()
            return true
        }
        if removed { Task { @MainActor [weak self] in self?.publish() } }
    }

    @MainActor
    private func publish() {
        let active = lock.withLock { slots.compactMap(\.observation) }
        resolved(active)
    }
}
#endif

#if os(macOS)
import Foundation
import MenuBarVisibilityBridge

/// Owns the asynchronous, process-bound visibility assertion and its recovery.
@MainActor
final class MenuBarNativeVisibility {
    private struct Pending {
        let assertion: Any
        let completion: CheckedContinuation<Bool, Never>
    }

    var available: Bool { MacToolsMenuBarVisibilityAvailable() }
    private var active: Any?
    private var pending: Pending?
    private var timeout: Task<Void, Never>?
    private var generation = 0

    func restrict(to bundles: Set<String>) async -> Bool {
        guard pending == nil, available else { return false }
        generation += 1
        let request = generation
        return await withCheckedContinuation { continuation in
            // Hidden Bar's known system item range keeps the platform controls eligible to remain visible.
            let allowedSystemItems = (0..<64).map { NSNumber(value: $0) }
            guard let assertion = MacToolsBeginMenuBarVisibility(allowedSystemItems, bundles.sorted(), { [weak self] raw, success in
                // The bridge delivers completion on the main queue.
                let handle = CompletedAssertion(raw: raw)
                MainActor.assumeIsolated {
                    guard let self, request == self.generation, self.pending != nil else {
                        MacToolsEndMenuBarVisibility(handle.raw)
                        return
                    }
                    self.finish(activated: success)
                }
            }) else {
                continuation.resume(returning: false)
                return
            }
            pending = Pending(assertion: assertion, completion: continuation)
            timeout = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
                guard let self, request == generation else { return }
                restore()
            }
        }
    }

    func restore() {
        generation += 1
        finish(activated: false)
        MacToolsEndMenuBarVisibility(active)
        active = nil
    }

    private func finish(activated: Bool) {
        timeout?.cancel()
        timeout = nil
        guard let request = pending else { return }
        pending = nil
        if activated {
            MacToolsEndMenuBarVisibility(active)
            active = request.assertion
        } else {
            MacToolsEndMenuBarVisibility(request.assertion)
        }
        request.completion.resume(returning: activated)
    }

    // The Objective-C object is consumed only on the queue guaranteed by the bridge.
    private struct CompletedAssertion: @unchecked Sendable { let raw: Any? }
}
#endif

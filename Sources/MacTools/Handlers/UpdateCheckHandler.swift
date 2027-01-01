#if os(macOS)
import Combine
import MacToolsCore

@MainActor
final class UpdateCheckHandler: ObservableObject {
    enum Status: Equatable {
        case idle
        case checking
        case current
        case noRelease
        case available(ReleaseAnnouncement.Update)
        case unavailable
    }

    @Published private(set) var status: Status = .idle
    private var work: Task<Void, Never>?

    func check(installedVersion: String) {
        guard work == nil else { return }
        status = .checking
        work = Task { [weak self] in
            let result: Status
            do {
                if let release = try await ReleaseFeed.latest() {
                    result = switch release.compare(with: installedVersion) {
                    case .newer(let update): .available(update)
                    case .current: .current
                    case nil: .unavailable
                    }
                } else {
                    result = .noRelease
                }
            } catch {
                result = .unavailable
            }
            guard let self, !Task.isCancelled else { return }
            status = result
            work = nil
        }
    }

    func cancel() {
        work?.cancel()
        work = nil
        if status == .checking { status = .idle }
    }
}
#endif

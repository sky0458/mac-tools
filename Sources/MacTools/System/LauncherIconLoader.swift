#if os(macOS)
import AppKit
import QuickLookThumbnailing
import MacToolsCore

/// Fetches small native file icons on demand with one active Quick Look request.
@MainActor
final class LauncherIconLoader {
    private struct Request {
        let request: QLThumbnailGenerator.Request
        let continuation: CheckedContinuation<CGImage?, Never>
    }

    private let cache = NSCache<NSURL, NSImage>()
    private let generator = QLThumbnailGenerator.shared
    private let system = LauncherTargetSystem()
    private let localIcons = SettingsFile.launcherIconsDirectory()
    private var active: [UUID: Request] = [:]
    private var tail: Task<Void, Never>?
    private var sequence: UInt64 = 0
    private var stopped = false

    init() {
        cache.countLimit = 64
        cache.totalCostLimit = 2 * 1024 * 1024
    }

    func icon(for item: LauncherItem) async -> NSImage? {
        if let localIcons, let id = item.customIconID, LauncherCustomIcon.validID(id),
           let prepared = await icon(at: localIcons.appendingPathComponent("\(id).png"), copied: true) {
            return prepared
        }
        guard !Task.isCancelled, let url = system.iconLocation(for: item.target) else { return nil }
        return await icon(at: url, copied: false)
    }

    private func icon(at url: URL, copied: Bool) async -> NSImage? {
        guard !stopped, url.isFileURL,
              url.host.map({ $0.isEmpty || $0 == "localhost" }) ?? true else { return nil }
        let key = url.standardizedFileURL as NSURL
        if let hit = cache.object(forKey: key) { return hit }
        let preceding = tail
        sequence &+= 1
        let generation = sequence
        let worker = Task<CGImage?, Never> { [weak self] in
            await preceding?.value
            guard let self, !Task.isCancelled, !self.stopped else { return nil }
            if copied {
                return await Task.detached(priority: .utility) { LauncherCustomIconAdapter.readStoredIcon(url) }.value
            }
            let local = await Task.detached(priority: .utility) {
                (try? url.resourceValues(forKeys: [.volumeIsLocalKey]).volumeIsLocal) == true
            }.value
            guard local, !Task.isCancelled, !self.stopped else { return nil }
            return await self.render(url)
        }
        tail = Task { _ = await worker.value }
        defer { if sequence == generation { tail = nil } }
        let bitmap = await withTaskCancellationHandler {
            await worker.value
        } onCancel: {
            worker.cancel()
        }
        guard !Task.isCancelled, !stopped, let bitmap, bitmap.width <= 128, bitmap.height <= 128 else { return nil }
        let icon = NSImage(cgImage: bitmap, size: NSSize(width: 36, height: 36))
        cache.setObject(icon, forKey: key, cost: bitmap.height * bitmap.bytesPerRow)
        return icon
    }

    func stop() {
        stopped = true
        for id in Array(active.keys) { cancel(id) }
        cache.removeAllObjects()
    }

    private func render(_ url: URL) async -> CGImage? {
        let id = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard !Task.isCancelled, !stopped else {
                    continuation.resume(returning: nil)
                    return
                }
                let request = QLThumbnailGenerator.Request(
                    fileAt: url, size: CGSize(width: 36, height: 36), scale: 2, representationTypes: .icon
                )
                active[id] = Request(request: request, continuation: continuation)
                generator.generateBestRepresentation(for: request) { [weak self] representation, _ in
                    let image = representation?.cgImage
                    Task { @MainActor in self?.complete(id, image: image) }
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.cancel(id) }
        }
    }

    private func complete(_ id: UUID, image: CGImage?) {
        active.removeValue(forKey: id)?.continuation.resume(returning: image)
    }

    private func cancel(_ id: UUID) {
        guard let entry = active.removeValue(forKey: id) else { return }
        generator.cancel(entry.request)
        entry.continuation.resume(returning: nil)
    }
}
#endif

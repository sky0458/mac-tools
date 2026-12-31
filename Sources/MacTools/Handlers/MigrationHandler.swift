#if os(macOS)
import Combine
import Foundation
import MacToolsCore

@MainActor
final class MigrationHandler: ObservableObject {
    @Published private(set) var icePreview: IceMigrationPreview?
    @Published private(set) var working = false
    @Published private(set) var problem: String?
    private var work: Task<Void, Never>?

    func inspectIce(_ url: URL) {
        work?.cancel()
        working = true
        problem = nil
        icePreview = nil
        let worker = Task.detached(priority: .userInitiated) {
            let contents = try MigrationSourceAdapter.file(url, limit: IceMigrationPreview.maximumBytes)
            try Task.checkCancellation()
            return try IceMigrationPreview.inspect(contents)
        }
        work = Task { [weak self] in
            let result = await withTaskCancellationHandler { await worker.result } onCancel: { worker.cancel() }
            guard let self, !Task.isCancelled else { return }
            self.work = nil
            self.working = false
            switch result {
            case .success(let preview): self.icePreview = preview
            case .failure(let error): self.problem = self.previewMessage(error)
            }
        }
    }

    private func previewMessage(_ error: any Error) -> String {
        switch error {
        case IceMigrationPreview.Failure.invalidPreferences:
            return "无法解析这个偏好文件。"
        case IceMigrationPreview.Failure.unsupportedPreferences:
            return "请选择包含 Ice 配置的偏好副本。"
        case IceMigrationPreview.Failure.sizeLimit, BoundedFileReader.Failure.sizeLimit:
            return "文件超过 Ice 偏好的 2 MiB 限制。"
        default:
            return "无法读取所选文件，请检查文件位置。"
        }
    }
}
#endif

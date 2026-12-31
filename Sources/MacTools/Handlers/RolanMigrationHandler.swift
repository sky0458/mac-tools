#if os(macOS)
import Combine
import Foundation
import MacToolsCore

/// Reads an explicitly chosen launcher export and publishes its preview.
@MainActor
final class RolanMigrationHandler: ObservableObject {
    @Published private(set) var preview: RolanMigrationPreview?
    @Published private(set) var working = false
    @Published private(set) var problem: String?

    func inspect(_ url: URL) {
        guard !working else { return }
        working = true
        problem = nil
        preview = nil
        let worker = Task.detached(priority: .userInitiated) {
            let raw = try MigrationSourceAdapter.file(url, limit: RolanMigrationPreview.maximumBytes)
            if url.pathExtension.lowercased() == "csv" { return try RolanMigrationPreview.csv(raw) }
            return try RolanMigrationPreview.json(raw)
        }
        Task { [weak self] in
            guard let self else { return }
            defer { self.working = false }
            do {
                self.preview = try await worker.value
            } catch {
                self.problem = switch error {
                case RolanMigrationPreview.Failure.invalidDocument: "无法读取 Rolan 数据或导出 JSON。"
                case RolanMigrationPreview.Failure.unsupportedVersion: "当前支持 Rolan 的 v1 数据。"
                case RolanMigrationPreview.Failure.invalidCSV: "CSV 编码或引号格式有误。"
                case RolanMigrationPreview.Failure.sizeLimit, BoundedFileReader.Failure.sizeLimit: "所选文件超过 16 MiB。"
                default: "无法读取所选文件。"
                }
            }
        }
    }
}
#endif

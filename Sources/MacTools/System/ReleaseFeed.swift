#if os(macOS)
import Foundation
import MacToolsCore

enum ReleaseFeed {
    private enum Failure: Error { case unexpectedResponse, responseTooLarge }

    static func latest() async throws -> ReleaseAnnouncement? {
        guard let endpoint = URL(string: "https://api.github.com/repos/sky0458/mac-tools/releases/latest") else {
            throw Failure.unexpectedResponse
        }
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse, http.url == endpoint else { throw Failure.unexpectedResponse }
        if http.statusCode == 404 { return nil }
        guard http.statusCode == 200 else { throw Failure.unexpectedResponse }

        var data = Data()
        data.reserveCapacity(8192)
        for try await byte in bytes {
            guard data.count < 256 * 1024 else { throw Failure.responseTooLarge }
            data.append(byte)
        }
        return try JSONDecoder().decode(ReleaseAnnouncement.self, from: data)
    }
}
#endif

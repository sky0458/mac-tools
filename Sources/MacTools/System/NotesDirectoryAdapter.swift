#if os(macOS)
import Foundation
import MacToolsCore

enum NotesDirectoryAdapter {
    static func bookmark(for directory: URL) -> Data? {
        try? directory.bookmarkData(options: [.minimalBookmark], includingResourceValuesForKeys: nil, relativeTo: nil)
    }

    static func resolve(_ reference: NotesWorkspaces.Reference) -> URL {
        guard let data = reference.bookmark else { return reference.directory }
        var stale = false
        return (try? URL(resolvingBookmarkData: data, options: [.withoutUI, .withoutMounting],
                         relativeTo: nil, bookmarkDataIsStale: &stale)) ?? reference.directory
    }
}
#endif

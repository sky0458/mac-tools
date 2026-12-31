import Foundation

/// Keeps the set of opened papers separate from their temporary presentation.
public struct NotesWindowSession: Sendable {
    public private(set) var openNotes: [UUID] = []
    public private(set) var isPresented = false

    public init() {}

    public var visibleNotes: [UUID] { isPresented ? openNotes : [] }
    public var canOpenAnother: Bool { openNotes.count < NotesWorkspace.maximumVisible }

    @discardableResult
    public mutating func open(_ id: UUID) -> Bool {
        if openNotes.contains(id) { return true }
        guard canOpenAnother else { return false }
        openNotes.append(id)
        return true
    }

    public mutating func close(_ id: UUID) { openNotes.removeAll { $0 == id } }

    public mutating func setPresented(_ shown: Bool) { isPresented = shown }
}

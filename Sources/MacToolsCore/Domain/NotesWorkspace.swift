import Foundation

/// Portable workspace metadata. Markdown text is stored separately from the index.
public struct NotesWorkspace: Codable, Equatable, Sendable {
    public enum Failure: Error, Equatable {
        case invalidWorkspace, workspaceChanged, tooManyNotes, unknownNote, invalidText, textTooLarge
    }

    public enum Paper: String, Codable, CaseIterable, Sendable {
        case yellow, blue, green, rose, plain
    }

    public enum ImageSize: String, Codable, Sendable {
        case fit, compact, title
    }

    public struct Metadata: Codable, Equatable, Sendable {
        public var title: String
        public var summary: String
        public var group: UUID?
        public var open: Bool
        public var pinned: Bool
        public var trashed: Bool
        public var paper: Paper
        public var imageSizes: [String: ImageSize]

        public init(title: String = "", summary: String = "", group: UUID? = nil, open: Bool = false,
                    pinned: Bool = false, trashed: Bool = false, paper: Paper = .yellow, imageSizes: [String: ImageSize] = [:]) {
            self.title = title
            self.summary = summary
            self.group = group
            self.open = open
            self.pinned = pinned
            self.trashed = trashed
            self.paper = paper
            self.imageSizes = imageSizes
        }

        public var name: String {
            if !title.isEmpty { return title }
            return summary.isEmpty ? "未命名便签" : summary
        }

        private enum CodingKeys: String, CodingKey {
            case title, summary, group, open, pinned, trashed, paper
            case imageSizes = "image_sizes"
        }

        public init(from decoder: any Decoder) throws {
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            self.init(title: try fields.decodeIfPresent(String.self, forKey: .title) ?? "",
                      summary: try fields.decodeIfPresent(String.self, forKey: .summary) ?? "",
                      group: try fields.decodeIfPresent(UUID.self, forKey: .group),
                      open: try fields.decodeIfPresent(Bool.self, forKey: .open) ?? false,
                      pinned: try fields.decodeIfPresent(Bool.self, forKey: .pinned) ?? false,
                      trashed: try fields.decodeIfPresent(Bool.self, forKey: .trashed) ?? false,
                      paper: try fields.decodeIfPresent(Paper.self, forKey: .paper) ?? .yellow,
                      imageSizes: try fields.decodeIfPresent([String: ImageSize].self, forKey: .imageSizes) ?? [:])
        }
    }

    public struct Entry: Identifiable, Equatable, Sendable {
        public let id: UUID
        public let metadata: Metadata
    }

    public static let maximumNotes = 512
    public static let maximumGroups = 64
    public static let maximumVisible = 12
    public static let maximumTextBytes = 256 * 1024
    static let maximumIndexBytes = 4 * 1024 * 1024
    private static let emptyID = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))

    public let version: Int
    public let id: UUID
    public let name: String
    public private(set) var groups: [String: String]
    public private(set) var notes: [String: Metadata]

    public init(id: UUID = UUID(), name: String = "便签") {
        version = 1
        self.id = id
        self.name = name
        groups = [:]
        notes = [:]
    }

    public var entries: [Entry] {
        notes.compactMap { key, metadata in
            UUID(uuidString: key).map { Entry(id: $0, metadata: metadata) }
        }.sorted {
            let order = $0.metadata.name.localizedStandardCompare($1.metadata.name)
            return order == .orderedSame ? $0.id.uuidString < $1.id.uuidString : order == .orderedAscending
        }
    }

    func metadata(for id: UUID) -> Metadata? { notes[Self.key(id)] }

    mutating func add(_ metadata: Metadata, for id: UUID) throws {
        guard notes.count < Self.maximumNotes else { throw Failure.tooManyNotes }
        guard notes[Self.key(id)] == nil else { throw Failure.invalidWorkspace }
        notes[Self.key(id)] = metadata
        try validate()
    }

    public func validate() throws {
        guard version == 1, id != Self.emptyID, Self.validName(name, maximum: 80),
              notes.count <= Self.maximumNotes, groups.count <= Self.maximumGroups,
              groups.allSatisfy({ Self.validKey($0.key) && Self.validName($0.value, maximum: 64) }),
              notes.values.filter(\.open).count <= Self.maximumVisible else { throw Failure.invalidWorkspace }
        for (key, note) in notes {
            guard Self.validKey(key), note.title.unicodeScalars.count <= 80, note.summary.unicodeScalars.count <= 80,
                  note.group.map({ groups[Self.key($0)] != nil }) ?? true, !note.trashed || !note.open,
                  note.imageSizes.count <= 128, note.imageSizes.keys.allSatisfy({ $0.utf8.count <= 160 })
            else { throw Failure.invalidWorkspace }
        }
    }

    static func key(_ id: UUID) -> String { id.uuidString.lowercased() }

    private static func validKey(_ key: String) -> Bool {
        guard let id = UUID(uuidString: key) else { return false }
        return id != emptyID && key == Self.key(id)
    }

    private static func validName(_ name: String, maximum: Int) -> Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && name.unicodeScalars.count <= maximum
    }

    static func text(from data: Data) throws -> String {
        guard data.count <= maximumTextBytes else { throw Failure.textTooLarge }
        guard let text = String(data: data, encoding: .utf8) else { throw Failure.invalidText }
        return text
    }
}

/// The editor's exact saved baseline and the metadata for its workspace and note.
public struct NoteDocument: Equatable, Sendable {
    public let workspaceID: UUID
    public let id: UUID
    public let metadata: NotesWorkspace.Metadata
    public let contents: Data
    public let text: String
    public let recovery: URL?

    init(workspaceID: UUID, id: UUID, metadata: NotesWorkspace.Metadata, contents: Data, recovery: URL?) throws {
        self.workspaceID = workspaceID
        self.id = id
        self.metadata = metadata
        self.contents = contents
        self.text = try NotesWorkspace.text(from: contents)
        self.recovery = recovery
    }
}

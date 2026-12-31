import Foundation

/// A display projection. Parsing never edits the Markdown document.
public enum NoteMarkdown {
    public enum Kind: Equatable, Sendable {
        case paragraph, heading(Int), quote, list(marker: String, indentation: Int), task(checked: Bool, indentation: Int)
        case code, blank
    }

    public struct Span: Equatable, Sendable {
        public enum Style: Equatable, Sendable {
            case plain, strong, emphasis, code, strike, link(URL)
        }

        public let text: String
        public let style: Style
    }

    public struct Block: Equatable, Sendable {
        public let kind: Kind
        public let spans: [Span]
    }

    private struct Fence {
        let marker: Character
        let length: Int
        let trailing: String
    }

    private static let heading = try! NSRegularExpression(pattern: #"^ {0,3}(#{1,6})[ \t]+(.*)$"#)
    private static let quote = try! NSRegularExpression(pattern: #"^ {0,3}>[ \t]?(.*)$"#)
    private static let list = try! NSRegularExpression(
        pattern: #"^([ \t]*)([-+*]|[0-9]{1,9}[.)])[ \t]+(?:\[([ xX])\](?:[ \t]+|$))?(.*)$"#
    )
    private static let inline = try! NSRegularExpression(
        pattern: #"(?<!\\)\x60([^\x60]+)\x60|(?<!\\)\*\*([^*]+)\*\*|(?<!\\)__([^_]+)__|(?<!\\)\*([^*]+)\*|(?<![\p{L}\p{N}\\])_([^_]+)_(?![\p{L}\p{N}])|(?<!\\)~~([^~]+)~~|(?<![!\\])\[([^\]]+)\]\((https?://[^)\s]+)\)"#
    )

    public static func project(_ source: String) throws -> [Block] {
        guard source.utf8.count <= NotesWorkspace.maximumTextBytes else { throw NotesWorkspace.Failure.textTooLarge }
        let text = source.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        var result: [Block] = []
        var openFence: Fence?
        for slice in text.split(separator: "\n", omittingEmptySubsequences: false) {
            try Task.checkCancellation()
            let line = String(slice)
            let fence = fence(in: line)
            if let open = openFence {
                if let fence, fence.marker == open.marker, fence.length >= open.length, fence.trailing.isEmpty {
                    openFence = nil
                } else {
                    result.append(Block(kind: .code, spans: [Span(text: line, style: .code)]))
                }
                continue
            }
            if let fence {
                openFence = fence
            } else {
                result.append(block(for: line))
            }
        }
        return result
    }

    private static func block(for line: String) -> Block {
        let raw = line as NSString
        let range = NSRange(location: 0, length: raw.length)
        if line.trimmingCharacters(in: .whitespaces).isEmpty {
            return Block(kind: .blank, spans: [])
        }
        if let match = heading.firstMatch(in: line, range: range) {
            return Block(kind: .heading(match.range(at: 1).length), spans: spans(in: raw.substring(with: match.range(at: 2))))
        }
        if let match = quote.firstMatch(in: line, range: range) {
            return Block(kind: .quote, spans: spans(in: raw.substring(with: match.range(at: 1))))
        }
        if let match = list.firstMatch(in: line, range: range) {
            let indentation = min(match.range(at: 1).length, 12)
            let marker = raw.substring(with: match.range(at: 2))
            let mark = match.range(at: 3)
            let kind: Kind = mark.location == NSNotFound
                ? .list(marker: marker, indentation: indentation)
                : .task(checked: raw.substring(with: mark) != " ", indentation: indentation)
            return Block(kind: kind, spans: spans(in: raw.substring(with: match.range(at: 4))))
        }
        return Block(kind: .paragraph, spans: spans(in: line))
    }

    private static func fence(in line: String) -> Fence? {
        let spaces = line.prefix(while: { $0 == " " }).count
        guard spaces <= 3 else { return nil }
        let tail = line.dropFirst(spaces)
        guard let marker = tail.first, marker == "\u{60}" || marker == "~" else { return nil }
        let length = tail.prefix(while: { $0 == marker }).count
        guard length >= 3 else { return nil }
        let trailing = tail.dropFirst(length).trimmingCharacters(in: .whitespaces)
        return Fence(marker: marker, length: length, trailing: trailing)
    }

    private static func spans(in line: String) -> [Span] {
        let raw = line as NSString
        let range = NSRange(location: 0, length: raw.length)
        var offset = 0
        var result: [Span] = []
        for match in inline.matches(in: line, range: range) {
            if match.range.location > offset {
                result.append(Span(text: raw.substring(with: NSRange(location: offset, length: match.range.location - offset)),
                                   style: .plain))
            }
            result.append(span(match, in: raw))
            offset = NSMaxRange(match.range)
        }
        if offset < raw.length { result.append(Span(text: raw.substring(from: offset), style: .plain)) }
        return result
    }

    private static func span(_ match: NSTextCheckingResult, in raw: NSString) -> Span {
        let treated: [Span.Style] = [.code, .strong, .strong, .emphasis, .emphasis, .strike]
        for (index, style) in treated.enumerated() {
            let captured = match.range(at: index + 1)
            if captured.location != NSNotFound { return Span(text: raw.substring(with: captured), style: style) }
        }
        let address = match.range(at: 8)
        if address.location != NSNotFound, let url = URL(string: raw.substring(with: address)), url.host?.isEmpty == false {
            return Span(text: raw.substring(with: match.range(at: 7)), style: .link(url))
        }
        return Span(text: raw.substring(with: match.range), style: .plain)
    }
}

/// Bounds preview parsing to a single worker across open paper windows.
public actor NoteMarkdownRenderer {
    public init() {}

    public func project(_ source: String) throws -> [NoteMarkdown.Block] {
        try NoteMarkdown.project(source)
    }
}

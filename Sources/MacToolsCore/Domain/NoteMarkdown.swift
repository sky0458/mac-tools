import Foundation

/// A display projection. Parsing never edits the Markdown document.
public enum NoteMarkdown {
    public enum Kind: Equatable, Sendable {
        case paragraph, heading(Int), quote, list(marker: String, indentation: Int), task(checked: Bool, indentation: Int)
        case code, blank
    }

    public struct Span: Equatable, Sendable {
        public enum Style: Equatable, Sendable {
            case plain, strong, emphasis, code, strike, link(URL), image(NoteAssetReference?)
        }

        public let text: String
        public let style: Style
    }

    public struct Block: Equatable, Sendable {
        public let kind: Kind
        public let spans: [Span]
        public let taskOffset: Int?

        init(kind: Kind, spans: [Span], taskOffset: Int? = nil) {
            self.kind = kind
            self.spans = spans
            self.taskOffset = taskOffset
        }
    }

    public struct TextEdit: Equatable, Sendable {
        public let range: NSRange
        public let replacement: String
    }

    public struct IndentationEdit: Equatable, Sendable {
        public let edit: TextEdit
        public let selection: NSRange
    }

    private struct SourceLine {
        let text: String
        let start: Int
        let end: Int
        let contentEnd: Int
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
        pattern: #"(?<!\\)\x60([^\x60]+)\x60|(?<!\\)\*\*([^*]+)\*\*|(?<!\\)__([^_]+)__|(?<!\\)\*([^*]+)\*|(?<![\p{L}\p{N}\\])_([^_]+)_(?![\p{L}\p{N}])|(?<!\\)~~([^~]+)~~|(?<![!\\])\[([^\[\]]{1,300})\]\((https?://[^)\s]{1,2048})\)|(?<!\\)!\[([^\[\]]{0,240})\]\((<[^>]{1,720}>|[^)]{1,720})\)"#
    )

    public static func project(_ source: String) throws -> [Block] {
        guard source.utf8.count <= NotesWorkspace.maximumTextBytes else { throw NotesWorkspace.Failure.textTooLarge }
        let raw = source as NSString
        var result: [Block] = []
        var openFence: Fence?
        var offset = 0
        while offset < raw.length {
            try Task.checkCancellation()
            let line = sourceLine(in: raw, at: offset)
            offset = line.end
            if changeFence(in: line.text, open: &openFence) { continue }
            if openFence != nil {
                result.append(Block(kind: .code, spans: [Span(text: line.text, style: .code)]))
            } else {
                result.append(block(for: line))
            }
        }
        if source.last?.isNewline == true, openFence == nil { result.append(Block(kind: .blank, spans: [])) }
        return result
    }

    /// Resolves the checked marker against the current source and preserves the surrounding Markdown.
    public static func toggleTask(in source: String, at offset: Int) -> TextEdit? {
        guard source.utf8.count <= NotesWorkspace.maximumTextBytes else { return nil }
        let raw = source as NSString
        guard (0..<raw.length).contains(offset) else { return nil }
        let line = sourceLine(in: raw, at: offset)
        guard let match = listMatch(in: line.text), match.range(at: 3).location != NSNotFound,
              line.start + match.range(at: 3).location == offset, !insideFence(raw, before: line.start) else { return nil }
        let mark = NSRange(location: offset, length: 1)
        return TextEdit(range: mark, replacement: raw.substring(with: mark) == " " ? "x" : " ")
    }

    /// Continues a plain, numbered, or task list at the end of a source line.
    public static func continueList(in source: String, at caret: Int) -> TextEdit? {
        guard source.utf8.count <= NotesWorkspace.maximumTextBytes else { return nil }
        let raw = source as NSString
        guard (0...raw.length).contains(caret), raw.length > 0 else { return nil }
        let line = sourceLine(in: raw, at: caret)
        guard caret == line.contentEnd, let match = listMatch(in: line.text),
              !insideFence(raw, before: line.start) else { return nil }
        let text = line.text as NSString
        let indent = text.substring(with: match.range(at: 1))
        let body = text.substring(with: match.range(at: 4))
        if body.trimmingCharacters(in: .whitespaces).isEmpty {
            return TextEdit(range: NSRange(location: line.start, length: line.contentEnd - line.start), replacement: indent)
        }
        let marker = text.substring(with: match.range(at: 2))
        let following = if let number = Int(marker.dropLast()), let delimiter = marker.last {
            "\(number + 1)\(delimiter)"
        } else {
            marker
        }
        let task = match.range(at: 3).location != NSNotFound
        let insertion = newline(in: raw, line: line) + indent + following + (task ? " [ ] " : " ")
        return TextEdit(range: NSRange(location: caret, length: 0), replacement: insertion)
    }

    /// Indents the current or selected source lines by four columns, retaining line endings and the selected content.
    public static func changeIndentation(in source: String, selection: NSRange, outdent: Bool) -> IndentationEdit? {
        let raw = source as NSString
        guard source.utf8.count <= NotesWorkspace.maximumTextBytes,
              selection.location >= 0, selection.location <= raw.length,
              selection.length >= 0, selection.length <= raw.length - selection.location else { return nil }
        let start = sourceLine(in: raw, at: selection.location).start
        let end = selection.location + selection.length
        let finalLine = sourceLine(in: raw, at: selection.length == 0 ? end : end - 1)
        var prefixChanges: [(start: Int, removed: Int, added: Int)] = []
        var replacement = ""
        var offset = start
        while true {
            let line = sourceLine(in: raw, at: offset)
            let removed = outdent ? indentationToRemove(in: raw, line: line) : 0
            let added = outdent ? 0 : 4
            if removed != 0 || added != 0 { prefixChanges.append((line.start, removed, added)) }
            if !outdent { replacement += "    " }
            let suffix = line.start + removed
            replacement += raw.substring(with: NSRange(location: suffix, length: line.end - suffix))
            if line.start == finalLine.start { break }
            offset = line.end
        }
        guard !prefixChanges.isEmpty else { return nil }
        func adjusted(_ position: Int) -> Int {
            prefixChanges.reduce(position) { result, change in
                guard position >= change.start else { return result }
                return result + change.added - min(change.removed, position - change.start)
            }
        }
        let newStart = adjusted(selection.location)
        return IndentationEdit(edit: TextEdit(range: NSRange(location: start, length: finalLine.end - start), replacement: replacement),
                               selection: NSRange(location: newStart, length: adjusted(end) - newStart))
    }

    private static func indentationToRemove(in raw: NSString, line: SourceLine) -> Int {
        let count = min(4, line.contentEnd - line.start)
        for index in 0..<count {
            let character = raw.character(at: line.start + index)
            if character == 9 { return index + 1 }
            if character != 32 { return index }
        }
        return count
    }

    private static func sourceLine(in raw: NSString, at offset: Int) -> SourceLine {
        var start = 0
        var end = 0
        var contentEnd = 0
        raw.getLineStart(&start, end: &end, contentsEnd: &contentEnd, for: NSRange(location: offset, length: 0))
        let text = raw.substring(with: NSRange(location: start, length: contentEnd - start))
        return SourceLine(text: text, start: start, end: end, contentEnd: contentEnd)
    }

    private static func newline(in raw: NSString, line: SourceLine) -> String {
        if line.end > line.contentEnd {
            return raw.substring(with: NSRange(location: line.contentEnd, length: line.end - line.contentEnd))
        }
        if line.start > 0 {
            let previous = raw.character(at: line.start - 1)
            if previous == 13 { return "\r" }
            if previous == 10, line.start > 1, raw.character(at: line.start - 2) == 13 { return "\r\n" }
        }
        return "\n"
    }

    private static func insideFence(_ raw: NSString, before limit: Int) -> Bool {
        var offset = 0
        var open: Fence?
        while offset < limit {
            let line = sourceLine(in: raw, at: offset)
            _ = changeFence(in: line.text, open: &open)
            offset = line.end
        }
        return open != nil
    }

    private static func listMatch(in line: String) -> NSTextCheckingResult? {
        list.firstMatch(in: line, range: NSRange(location: 0, length: line.utf16.count))
    }

    private static func block(for source: SourceLine) -> Block {
        let line = source.text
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
        if let match = listMatch(in: line) {
            let indentation = min(match.range(at: 1).length, 12)
            let marker = raw.substring(with: match.range(at: 2))
            let mark = match.range(at: 3)
            let kind: Kind = mark.location == NSNotFound
                ? .list(marker: marker, indentation: indentation)
                : .task(checked: raw.substring(with: mark) != " ", indentation: indentation)
            let offset = mark.location == NSNotFound ? nil : source.start + mark.location
            return Block(kind: kind, spans: spans(in: raw.substring(with: match.range(at: 4))), taskOffset: offset)
        }
        return Block(kind: .paragraph, spans: spans(in: line))
    }

    private static func changeFence(in line: String, open: inout Fence?) -> Bool {
        guard let marker = fence(in: line) else { return false }
        if let started = open {
            guard marker.marker == started.marker, marker.length >= started.length, marker.trailing.isEmpty else {
                return false
            }
            open = nil
        } else {
            open = marker
        }
        return true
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
        let path = match.range(at: 10)
        if path.location != NSNotFound {
            let reference = NoteAssetReference(markdownPath: raw.substring(with: path))
            return Span(text: raw.substring(with: match.range(at: 9)), style: .image(reference))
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

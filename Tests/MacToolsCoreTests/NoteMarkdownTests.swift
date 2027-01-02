import Foundation
import MacToolsCore
import Testing

struct NoteMarkdownTests {
    @Test func projectsCommonMarkdownWithUnicodeAndOriginalLineEndingsIntact() throws {
        let code = String(repeating: "\u{60}", count: 3)
        let source = [
            "# 标题",
            "普通 **粗体** 和 *斜体*，~~删线~~",
            "> 引用",
            "3. 编号",
            "  - [ ] 还没做",
            "- [x] 已完成",
            code + "swift",
            "# kept inside a fence",
            code,
            "[官方文档](https://example.com/notes)",
        ].joined(separator: "\r\n")
        let original = Data(source.utf8)

        let blocks = try NoteMarkdown.project(source)

        try #require(blocks.count == 8)
        #expect(blocks.map(\.kind) == [
            .heading(1), .paragraph, .quote, .list(marker: "3.", indentation: 0),
            .task(checked: false, indentation: 2), .task(checked: true, indentation: 0), .code, .paragraph,
        ])
        #expect(blocks[0].spans.map(\.text) == ["标题"])
        #expect(blocks[1].spans.filter { $0.style == .strong }.map(\.text) == ["粗体"])
        #expect(blocks[1].spans.filter { $0.style == .emphasis }.map(\.text) == ["斜体"])
        #expect(blocks[1].spans.filter { $0.style == .strike }.map(\.text) == ["删线"])
        #expect(blocks[6].spans.map(\.text) == ["# kept inside a fence"])
        #expect(blocks[7].spans.first?.style == .link(try #require(URL(string: "https://example.com/notes"))))
        #expect(Data(source.utf8) == original)
    }

    @Test func preservesCodeLiteralsAndExtractsOnlyTheWorkspaceImageReferences() throws {
        let inlineCode = "\u{60}x_y\u{60}"
        let source = inlineCode + " ![图](<../assets/shared%20image.png>) ![远程](https://example.com/file.png) [文件](file:///tmp/demo.md)"
        let blocks = try NoteMarkdown.project(source)
        let block = try #require(blocks.first)
        #expect(block.spans.first?.style == .code)
        #expect(block.spans.first?.text == "x_y")
        let imageStyles = block.spans.compactMap { span -> String? in
            if case .image(let reference) = span.style { return reference?.fileName ?? "unavailable" }
            return nil
        }
        #expect(imageStyles == ["shared image.png", "unavailable"])
        #expect(block.spans.last?.style == .plain)

        let large = String(repeating: "字", count: NotesWorkspace.maximumTextBytes)
        #expect(throws: NotesWorkspace.Failure.textTooLarge) { try NoteMarkdown.project(large) }
    }

    @Test func rejectsImageReferencesOutsideTheWorkspaceAssetFolder() throws {
        #expect(NoteAssetReference(markdownPath: "../assets/photo.jpeg")?.fileName == "photo.jpeg")
        for path in [
            "../assets/../elsewhere.png", "../assets/dir%2Foutside.png", "../assets/%2e%2e", "../assets/\\outside.png",
            "../assets/example.svg", "../assets/.hidden.jpg", "file:///local/picture.png", "https://example.com/image.jpg",
        ] {
            #expect(NoteAssetReference(markdownPath: path) == nil)
        }
    }

    @Test func togglesOnlyTheSelectedTaskMarkerInSourceWithUnicodeAndCRLF() throws {
        let source = "👩🏻‍💻 计划\r\n  2) [X] 保留编号\r\n- [ ] 下一项"
        let raw = source as NSString
        let mark = raw.range(of: "[X]").location + 1
        let blocks = try NoteMarkdown.project(source)
        #expect(blocks.compactMap(\.taskOffset).first == mark)
        let edit = try #require(NoteMarkdown.toggleTask(in: source, at: mark))
        #expect(edit.range == NSRange(location: mark, length: 1))
        #expect(raw.replacingCharacters(in: edit.range, with: edit.replacement) == source.replacingOccurrences(of: "[X]", with: "[ ]"))
        #expect(NoteMarkdown.toggleTask(in: source, at: mark + 1) == nil)

        let fenced = "~~~\r\n- [ ] 代码\r\n~~~"
        let codeMarker = (fenced as NSString).range(of: "[ ]").location + 1
        #expect(try NoteMarkdown.project(fenced).compactMap(\.taskOffset).isEmpty)
        #expect(NoteMarkdown.toggleTask(in: fenced, at: codeMarker) == nil)
    }

    @Test func continuesNumberedAndNestedTaskListsAndLeavesAnEmptyMarker() throws {
        let numbered = "标题\r\n  9) [x] 核对"
        let offset = numbered.utf16.count
        let next = try #require(NoteMarkdown.continueList(in: numbered, at: offset))
        #expect(next.range == NSRange(location: offset, length: 0))
        #expect(next.replacement == "\r\n  10) [ ] ")

        let bullet = "\t+ 子项"
        #expect(NoteMarkdown.continueList(in: bullet, at: bullet.utf16.count)?.replacement == "\n\t+ ")
        let empty = "旧行\n  - [ ] "
        let stop = try #require(NoteMarkdown.continueList(in: empty, at: empty.utf16.count))
        #expect((empty as NSString).replacingCharacters(in: stop.range, with: stop.replacement) == "旧行\n  ")

        let code = "~~~\n2. 代码"
        #expect(NoteMarkdown.continueList(in: code, at: code.utf16.count) == nil)
        #expect(NoteMarkdown.continueList(in: numbered, at: offset - 1) == nil)
        let lineEnded = "- 正文\r\n"
        #expect(NoteMarkdown.continueList(in: lineEnded, at: lineEnded.utf16.count) == nil)
    }

    @Test func indentsSelectedLinesAndReversesTheIndentationWithoutChangingLineEndings() throws {
        let source = "标题\r\n  - [ ] 待办\r\n\t- 第二项\r\n未选中"
        let raw = source as NSString
        let start = raw.range(of: "  - [ ]").location
        let end = raw.range(of: "未选中").location
        let selection = NSRange(location: start, length: end - start)

        let indent = try #require(NoteMarkdown.changeIndentation(in: source, selection: selection, outdent: false))
        let indented = raw.replacingCharacters(in: indent.edit.range, with: indent.edit.replacement)
        #expect(indented == "标题\r\n      - [ ] 待办\r\n    \t- 第二项\r\n未选中")
        #expect(indent.selection.location == start + 4)
        #expect(NSMaxRange(indent.selection) == end + 8)

        let outdent = try #require(NoteMarkdown.changeIndentation(in: indented, selection: indent.selection, outdent: true))
        #expect((indented as NSString).replacingCharacters(in: outdent.edit.range, with: outdent.edit.replacement) == source)
        #expect(outdent.selection == selection)
    }

    @Test func indentsAnEmptyEditorAndOutdentsWithoutLosingTheCaret() throws {
        let indent = try #require(NoteMarkdown.changeIndentation(in: "", selection: NSRange(location: 0, length: 0), outdent: false))
        #expect(indent.edit.replacement == "    ")
        #expect(indent.selection.location == 4)

        let source = "  \t- [ ] 🐈"
        let outdent = try #require(NoteMarkdown.changeIndentation(in: source, selection: NSRange(location: 2, length: 0), outdent: true))
        #expect(outdent.edit.replacement == "- [ ] 🐈")
        #expect(outdent.selection == NSRange(location: 0, length: 0))
        #expect(NoteMarkdown.changeIndentation(in: "- 平级", selection: NSRange(location: 0, length: 0), outdent: true) == nil)
    }
}

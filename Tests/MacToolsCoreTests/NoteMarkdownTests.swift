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

    @Test func leavesLocalReferencesAndCodeLiteralsUninterpretedAndBoundsPreviewSize() throws {
        let inlineCode = "\u{60}x_y\u{60}"
        let source = inlineCode + " ![图](../assets/shared.png) [文件](file:///tmp/demo.md) name_with_underscores"
        let blocks = try NoteMarkdown.project(source)
        let block = try #require(blocks.first)
        #expect(block.spans.first?.style == .code)
        #expect(block.spans.first?.text == "x_y")
        #expect(block.spans.dropFirst().allSatisfy { $0.style == .plain })

        let large = String(repeating: "字", count: NotesWorkspace.maximumTextBytes)
        #expect(throws: NotesWorkspace.Failure.textTooLarge) { try NoteMarkdown.project(large) }
    }
}

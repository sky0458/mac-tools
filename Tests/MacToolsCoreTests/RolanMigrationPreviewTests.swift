import Foundation
import MacToolsCore
import Testing

struct RolanMigrationPreviewTests {
    @Test func previewsAllSixExportTargetTypesInOrderAndKeepsSettingsSeparate() throws {
        let targets: [[String: Any]] = [
            ["kind": "app", "url": "file:///Applications/Fixture.app", "customIconFile": "fixture.png"],
            ["kind": "file", "url": "file:///Users/example/fixture.txt", "bookmark": "YQ==", "usageCount": 290],
            ["kind": "folder", "url": "file:///tmp/fixture"],
            ["kind": "url", "url": "https://example.test"],
            ["kind": "script", "url": "file:///tmp/fixture.sh"],
            ["kind": "system", "systemAction": "displaySleep"],
        ]
        let items = targets.enumerated().map { index, target in
            target.merging(["id": uuid(for: index + 1), "name": "Fixture \(index + 1)"]) { left, _ in left }
        }
        let preview = try json(groups: [group(100, items: items)], fields: [
            "exportedAt": "2025-09-24T12:00:00Z", "appVersion": "1.0.0",
            "settings": ["panelPinned": true, "hideAfterLaunch": true, "searchApplicationsFolder": false,
                         "toggleHotkey": ["keyCode": 49, "carbonModifiers": 2048], "themeID": "fixture"],
        ])

        #expect(preview.format == .export)
        #expect(preview.itemCount == 6)
        #expect(preview.customIconCount == 1)
        #expect(preview.groups[0].items.map(\.name) == (1...6).map { "Fixture \($0)" })
        #expect(preview.groups[0].items[1].usageCount == 290)
        #expect(preview.groups[0].items[5].target == .system(.sleepDisplay))
        #expect(preview.preferences?.hideAfterLaunch == false)
        #expect(preview.preferences?.hideOnClickOutside == false)
        #expect(preview.preferences?.shortcut == .assigned(Shortcut(keyCode: 49, keyLabel: "空格", modifiers: .option)))
        #expect(preview.issues == [.advancedSettings])
    }

    @Test func keepsValidRecordsAndFlagsDuplicateAndMalformedRows() throws {
        let entry = ["id": uuid(for: 1), "name": "Fixture", "kind": "app", "url": "file:///C:/Rolan/fixture.exe",
                     "customIconFile": "../private.png", "bookmark": "invalid!"]
        let invalid = ["id": uuid(for: 2), "name": "Invalid", "kind": "url", "url": "file:///tmp/fixture"]
        let preview = try json(groups: [group(99, items: [entry, entry, invalid]), group(98, items: [])])

        #expect(preview.format == .library)
        #expect(preview.groups.map(\.id) == [uuid(for: 99), uuid(for: 98)])
        #expect(preview.itemCount == 1)
        #expect(preview.skippedRows == 2)
        #expect(preview.customIconCount == 0)
        #expect(Set(preview.issues) == [.unresolvedTargets, .duplicateIDs, .invalidRows, .invalidMetadata])
    }

    @Test func csvAcceptsChineseHeadersWindowsPathsAndQuotedCommas() throws {
        let csv = "\u{feff}名称,类型,路径或网址\r\n\"资料,草稿\",文件,\"C:\\Users\\fixture.txt\"\r\n"
            + "常用, , https://example.test\r\n未知,其他,/tmp/example\r\n\"含\"\"引号\"\"\",文件夹,/tmp/example/"
        let preview = try RolanMigrationPreview.csv(Data(csv.utf8))
        #expect(preview.format == .csv)
        #expect(preview.groups[0].items.map(\.name) == ["资料,草稿", "常用", "含\"引号\""])
        #expect(preview.groups[0].items.first?.target == .local(kind: .file, path: "C:\\Users\\fixture.txt",
                                                               bookmark: nil, markedUnavailable: true))
        #expect(preview.groups[0].items[1].target == .website(URL(string: "https://example.test")!))
        #expect(preview.skippedRows == 1)
    }

    @Test func rejectsTruncationAndUnknownSchemaBeforeShowingAnImportablePreview() throws {
        #expect(throws: RolanMigrationPreview.Failure.invalidDocument) {
            try RolanMigrationPreview.json(Data(#"{"schemaVersion":1,"groups":["#.utf8))
        }
        #expect(throws: RolanMigrationPreview.Failure.unsupportedVersion) {
            try RolanMigrationPreview.json(Data(#"{"schemaVersion":2,"groups":[]}"#.utf8))
        }
        #expect(throws: RolanMigrationPreview.Failure.invalidCSV) {
            try RolanMigrationPreview.csv(Data("\"incomplete,field".utf8))
        }
    }

    private func uuid(for number: Int) -> String {
        String(format: "00000000-0000-4000-8000-%012d", number)
    }

    private func group(_ id: Int, items: [[String: Any]]) -> [String: Any] {
        ["id": uuid(for: id), "name": "Group \(id)", "emoji": "⭐️", "items": items]
    }

    private func json(groups: [[String: Any]], fields: [String: Any] = [:]) throws -> RolanMigrationPreview {
        let document: [String: Any] = ["schemaVersion": 1, "groups": groups]
        let data = try JSONSerialization.data(withJSONObject: document.merging(fields) { left, _ in left })
        return try RolanMigrationPreview.json(data)
    }
}

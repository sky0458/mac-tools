import Foundation
import MacToolsCore
import Testing

struct LauncherTargetsTests {
    @Test func normalizesWebsiteInputAndRejectsNonWebProtocols() {
        #expect(LauncherItem.Target.websiteAddress(" example.com/guide ")?.absoluteString == "https://example.com/guide")
        #expect(LauncherItem.Target.websiteAddress("http://example.com")?.host == "example.com")
        #expect(LauncherItem.Target.websiteAddress("https://") == nil)
        #expect(LauncherItem.Target.websiteAddress("file:///private/notes") == nil)
        #expect(LauncherItem.Target.websiteAddress("javascript:alert(1)") == nil)
    }

    @Test func roundTripsFileFolderAndWebsiteTargetsWithTheirReferences() throws {
        let file = LauncherFileReference(location: URL(fileURLWithPath: "/sample/quote.pdf"), bookmark: Data([1, 2, 3]))
        let folder = LauncherFileReference(location: URL(fileURLWithPath: "/sample/Folder", isDirectory: true), bookmark: nil)
        let website = try #require(LauncherItem.Target.websiteAddress("https://example.com/guide"))
        let entries = [
            LauncherItem(id: "file", name: "报价单", target: .file(file)),
            LauncherItem(id: "folder", name: "资料", target: .folder(folder)),
            LauncherItem(id: "web", name: "手册", target: .website(website)),
        ]
        let library = LauncherLibrary(groups: [LauncherGroup(id: "work", name: "工作", items: entries)])

        let reopened = try JSONDecoder().decode(LauncherLibrary.self, from: JSONEncoder().encode(library))

        try reopened.validate()
        #expect(reopened.search("") == entries)
    }

    @Test func rejectsStorageWithAWebsiteDisguisedAsALocalFile() throws {
        let website = try #require(LauncherItem.Target.websiteAddress("https://example.com"))
        let target = LauncherFileReference(location: website, bookmark: nil)
        let item = LauncherItem(id: "wrong", name: "错误目标", target: .file(target))
        var library = LauncherLibrary.initial

        #expect(throws: LauncherLibrary.Failure.invalidLibrary) {
            try library.apply(.addItem(item, group: "favorites"))
        }
        #expect(library.search("错误目标").isEmpty)
    }
}

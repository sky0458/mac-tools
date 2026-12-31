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
            try library.apply(.addItems([item], group: "favorites"))
        }
        #expect(library.search("错误目标").isEmpty)
    }

    @Test func rebindingKeepsTheItemIdentityAndRejectsTargetTypeChanges() throws {
        let old = URL(fileURLWithPath: "/sample/old.txt")
        let updated = URL(fileURLWithPath: "/sample/moved.txt")
        let initial = LauncherItem(
            id: "note", name: "笔记", aliases: [old.path, "Notes"],
            target: .file(LauncherFileReference(location: old, bookmark: nil))
        )
        var library = LauncherLibrary(groups: [LauncherGroup(id: "work", name: "工作", items: [initial])])
        let repaired = LauncherItem.Target.file(LauncherFileReference(location: updated, bookmark: Data([9])))
        let wrongType = LauncherItem.Target.folder(LauncherFileReference(location: updated, bookmark: nil))
        #expect(throws: LauncherLibrary.Failure.incompatibleTarget) {
            try library.apply(.rebindItem(id: initial.id, target: wrongType))
        }
        #expect(library.search("") == [initial])

        try library.apply(.rebindItem(id: initial.id, target: repaired))
        let result = try #require(library.search("Notes").first)
        #expect(result.id == initial.id)
        #expect(result.name == initial.name)
        #expect(result.aliases == [updated.path, "Notes"])
        #expect(result.target == repaired)
    }

    @Test func invalidBatchedDropDoesNotLeaveAnEarlierItemInTheGroup() throws {
        let first = LauncherItem(id: "same", name: "第一项", target: .application(bundleIdentifier: "example.One"))
        let second = LauncherItem(id: "same", name: "第二项", target: .application(bundleIdentifier: "example.Two"))
        var library = LauncherLibrary(groups: [LauncherGroup(id: "work", name: "工作")])

        #expect(throws: LauncherLibrary.Failure.duplicateIdentifier) {
            try library.apply(.addItems([first, second], group: "work"))
        }
        #expect(library.search("").isEmpty)
    }

    @Test func scriptApprovalAppliesOnlyToTheReviewedContentsAndReference() throws {
        let path = URL(fileURLWithPath: "/sample/task.sh")
        let reference = LauncherFileReference(location: path, bookmark: nil)
        let original = LauncherScript(reference: reference)
        let item = LauncherItem(id: "script", name: "任务", target: .script(original))
        let approved = String(repeating: "a", count: 64)
        let changed = String(repeating: "b", count: 64)
        var library = LauncherLibrary(groups: [LauncherGroup(id: "work", name: "工作", items: [item])])
        #expect(!original.hasReviewed(approved))
        #expect(throws: LauncherLibrary.Failure.invalidLibrary) {
            try library.apply(.reviewScript(id: item.id, reference: reference, digest: "invalid"))
        }

        try library.apply(.reviewScript(id: item.id, reference: reference, digest: approved))
        let reviewed = try #require(library.search("").first)
        #expect(reviewed.target == .script(LauncherScript(reference: reference, reviewedDigest: approved)))
        #expect(LauncherScript(reference: reference, reviewedDigest: approved).hasReviewed(approved))
        #expect(!LauncherScript(reference: reference, reviewedDigest: approved).hasReviewed(changed))

        let moved = LauncherFileReference(location: URL(fileURLWithPath: "/sample/other.sh"), bookmark: nil)
        try library.apply(.rebindItem(
            id: item.id, target: .script(LauncherScript(reference: moved, reviewedDigest: approved))
        ))
        #expect(library.search("").first?.target == .script(LauncherScript(reference: moved)))
    }

    @Test func reviewedSystemActionsStillRequireConfirmationForDestructiveOperations() throws {
        let imported = LauncherItem(id: "trash", name: "清空废纸篓", target: .system(action: .emptyTrash, reviewed: false))
        var library = LauncherLibrary(groups: [LauncherGroup(id: "utilities", name: "工具", items: [imported])])
        #expect(!LauncherSystemAction.emptyTrash.mayRun(reviewed: false, confirmed: true))

        #expect(throws: LauncherLibrary.Failure.systemActionChanged) {
            try library.apply(.reviewSystemAction(id: imported.id, action: .restart))
        }
        try library.apply(.reviewSystemAction(id: imported.id, action: .emptyTrash))

        #expect(library.search("").first?.target == .system(action: .emptyTrash, reviewed: true))
        #expect(!LauncherSystemAction.emptyTrash.mayRun(reviewed: true, confirmed: false))
        #expect(LauncherSystemAction.emptyTrash.mayRun(reviewed: true, confirmed: true))
        #expect(LauncherSystemAction.sleepDisplay.mayRun(reviewed: true, confirmed: false))
        #expect(!LauncherSystemAction.sleepDisplay.requiresAutomation)
    }
}

import Foundation
import MacToolsCore
import Testing

struct LauncherSearchIndexTests {
    @Test func matchesChineseEnglishPinyinInitialsAndAllMixedTerms() throws {
        let library = LauncherLibrary(groups: [
            LauncherGroup(id: "main", name: "常用", items: [
                item("wechat", "微信", aliases: ["WeChat"]),
                item("cq", "重庆资料"),
                item("bank", "银行"),
                item("vsc", "Visual Studio Code"),
                item("qq", "QQ 音乐"),
                item("cafe", "Café 工作台"),
            ]),
        ])
        let index = try LauncherSearchIndex(library: library)

        for (query, expected) in [
            ("wx", "wechat"), ("wei xin", "wechat"), ("微信 wechat", "wechat"),
            ("chongqing", "cq"), ("cq", "cq"), ("zhongqing", "cq"), ("yinhang", "bank"),
            ("VSC", "vsc"), ("visual code", "vsc"), ("ＱＱｙｙ", "qq"), ("cafe gzt", "cafe"),
        ] {
            #expect(index.search(query).first?.id == expected, "query \(query)")
        }
        #expect(index.search("微信 chongqing").isEmpty)
    }

    @Test func ranksByNameAndKeepsDuplicateTitlesInLibraryOrderWithTheirGroups() throws {
        let library = LauncherLibrary(groups: [
            LauncherGroup(id: "one", name: "工作", items: [
                item("alias", "收藏", aliases: ["微信"]), item("long", "微信开发工具"), item("a", "微信"),
            ]),
            LauncherGroup(id: "two", name: "生活", items: [item("b", "微信")]),
        ])
        let index = try LauncherSearchIndex(library: library)

        let results = index.search("微信")
        #expect(results.map(\.id) == ["a", "b", "long", "alias"])
        #expect(results.map(\.groupName) == ["工作", "生活", "工作", "工作"])
        #expect(index.search("微信", group: "two").map(\.id) == ["b"])
        #expect(library.directSearchResults("微信", group: "two").map(\.groupName) == ["生活"])
        #expect(index.search(" ", group: nil).map(\.id) == ["alias", "long", "a", "b"])
    }

    @Test func refreshesRenamedAndMovedItemsAndDropsRemovedItems() throws {
        var library = LauncherLibrary(groups: [
            LauncherGroup(id: "one", name: "工作", items: [item("a", "微信"), item("b", "重庆")]),
            LauncherGroup(id: "two", name: "归档"),
        ])
        let first = try LauncherSearchIndex(library: library)
        try library.apply(.renameItem(id: "a", name: "熊猫"))
        try library.apply(.moveItem(id: "a", toGroup: "two"))
        try library.apply(.removeItem("b"))

        let updated = try LauncherSearchIndex(library: library, reusing: first)

        #expect(updated.search("xm", group: "two").first?.groupName == "归档")
        #expect(updated.search("wx").isEmpty)
        #expect(updated.search("cq").isEmpty)
        #expect(first.search("wx", group: "one").map(\.id) == ["a"])
    }

    @Test func appliesBrowseOrderAndPinsAndStillRanksStrongerSearchMatchesFirst() throws {
        var library = LauncherLibrary(groups: [
            LauncherGroup(id: "one", name: "工作", items: [
                item("b", "Beta", aliases: ["Archive"]),
                item("a", "Archive"),
            ]),
            LauncherGroup(id: "two", name: "生活", items: [item("z", "Zulu", aliases: ["Archive"])]),
        ])
        try library.apply(.setPinned(item: "z", pinned: true))

        let preferred = try LauncherSearchIndex(library: library)
        #expect(preferred.search("").map(\.id) == ["z", "b", "a"])
        #expect(preferred.search("archive").map(\.id) == ["a", "z", "b"])
        #expect(preferred.search("", group: "one").map(\.id) == ["b", "a"])
        #expect(library.directSearchResults("").map(\.id) == ["z", "b", "a"])

        try library.apply(.setSort(.name))
        let byName = try LauncherSearchIndex(library: library, reusing: preferred)
        #expect(byName.search("").map(\.id) == ["z", "a", "b"])
        #expect(library.directSearchResults("").map(\.id) == ["z", "a", "b"])
        try library.apply(.setPinned(item: "z", pinned: false))
        let unpinned = try LauncherSearchIndex(library: library, reusing: byName)
        #expect(unpinned.search("").map(\.id) == ["a", "b", "z"])
        #expect(library.groups.flatMap(\.items).map(\.id) == ["b", "a", "z"])
    }

    @Test func installedApplicationsAreOptInDeduplicatedAndSearchableAsATransientGroup() throws {
        var library = LauncherLibrary(groups: [
            LauncherGroup(id: "custom", name: "工作", items: [
                LauncherItem(id: "saved", name: "我的浏览器", target: .application(bundleIdentifier: "example.browser")),
            ]),
        ])
        let discovered = [
            LauncherItem(id: "installed:browser", name: "Browser", target: .application(bundleIdentifier: "example.Browser")),
            LauncherItem(id: "installed:music", name: "音乐", target: .application(bundleIdentifier: "example.music")),
            LauncherItem(id: "installed:duplicate", name: "音乐副本", target: .application(bundleIdentifier: "example.music")),
        ]
        #expect(library.includingInstalledApplications(discovered) == library)
        try library.apply(.setInstalledApplications(true))
        let snapshot = library.includingInstalledApplications(discovered)
        let index = try LauncherSearchIndex(library: snapshot)

        #expect(library.groups.map(\.id) == ["custom"])
        #expect(index.search("", group: LauncherLibrary.applicationDirectoryGroupID).map(\.id) == ["installed:music"])
        #expect(index.search("yy").first?.groupName == "应用目录")
        try library.apply(.setInstalledApplications(false))
        #expect(library.includingInstalledApplications(discovered) == library)
    }

    @Test func findsTheExpectedItemInOneHundredQueriesAgainstOneThousandEntries() throws {
        let names = ["重庆", "微信", "Visual Studio Code", "QQ 音乐", "开发前端"]
        let terms = ["chongqing", "wx", "vsc", "qqyy", "前端"]
        let items = (0..<1000).map { offset in
            item("fixture-\(offset)", "\(names[offset % names.count]) \(1000 + offset)")
        }
        let library = LauncherLibrary(groups: [LauncherGroup(id: "fixture", name: "测量", items: items)])
        let clock = ContinuousClock()
        let start = clock.now
        let index = try LauncherSearchIndex(library: library)
        let build = start.duration(to: clock.now)
        var samples = [Duration]()

        for offset in stride(from: 0, to: 1000, by: 10).enumerated().map({ $0.element + $0.offset % 5 }) {
            let query = "\(terms[offset % terms.count]) \(1000 + offset)"
            let start = clock.now
            let results = index.search(query)
            samples.append(start.duration(to: clock.now))
            #expect(results.first?.id == items[offset].id, "query \(query)")
        }
        let p95 = samples.sorted()[94]
        print("Launcher search fixture: cold build \(build), 100 queries P95 \(p95)")
    }

    private func item(_ id: String, _ name: String, aliases: [String] = []) -> LauncherItem {
        LauncherItem(id: id, name: name, aliases: aliases, target: .application(bundleIdentifier: "example.\(id)"))
    }
}

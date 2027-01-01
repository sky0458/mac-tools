import Foundation
import MacToolsCore
import Testing

struct IceMigrationPreviewTests {
    @Test func readsCurrentAndLegacyPreferencesAndPrioritizesTheCurrentBindings() throws {
        let sections: [[String: Any]] = [
            ["name": "Hidden", "hotkey": ["key": 122, "modifiers": 4], "controlItem": ["autosaveName": "duplicate"]],
            ["name": "Always Hidden", "hotkey": ["key": 111, "modifiers": 5], "controlItem": ["autosaveName": "duplicate"]],
        ]
        let source = try plist([
            "AutoRehide": true,
            "RehideInterval": 90.0,
            "RehideStrategy": 1,
            "ShowOnHover": true,
            "Hotkeys": [
                "ToggleHiddenSection": Data("[103,5]".utf8),
                "SearchMenuBarItems": Data("null".utf8),
            ],
            "Sections": try JSONSerialization.data(withJSONObject: sections),
            "NSStatusItem Preferred Position IceIcon": 42.5,
            "NSStatusItem Preferred Position HItem": 81.5,
            "MenuBarAppearanceConfigurationV2": Data([0x50]),
        ])

        let preview = try IceMigrationPreview.inspect(source)

        #expect(preview.autoCollapse == true)
        #expect(preview.delay == 30)
        #expect(preview.shortcuts[.hidden] == .assigned(.init(keyCode: 103, keyLabel: "F11", modifiers: [.control, .shift])))
        #expect(preview.shortcuts[.alwaysHidden] == .assigned(.init(keyCode: 111, keyLabel: "F12", modifiers: [.control, .shift])))
        #expect(preview.shortcuts[.search] == .disabled)
        #expect(preview.legacySectionCount == 2)
        #expect(preview.controlPositionCount == 2)
        #expect(preview.deferred == [.hover, .appearance, .layout])
        #expect(preview.issues == [.adjustedInterval, .ambiguousControlNames])
    }

    @Test func reportsMalformedOrRepeatedBindingsAndPreservesIndependentChoices() throws {
        let source = try plist([
            "AutoRehide": false,
            "RehideInterval": true,
            "RehideStrategy": 2,
            "Hotkeys": [
                "ToggleHiddenSection": Data("[122,4]".utf8),
                "ToggleAlwaysHiddenSection": Data("[122,4]".utf8),
                "SearchMenuBarItems": Data("[999,0]".utf8),
                "EnableIceBar": Data("[49,2]".utf8),
            ],
            "Sections": Data("{".utf8),
            "NSStatusItem Preferred Position HItem": true,
        ])

        let preview = try IceMigrationPreview.inspect(source)

        #expect(preview.autoCollapse == false)
        #expect(preview.delay == nil)
        #expect(preview.shortcuts.isEmpty)
        #expect(preview.issues == [.unsupportedValues, .damagedSections, .duplicateShortcuts])
        #expect(preview.deferred == [.advancedCollapse, .additionalShortcuts, .layout])
        #expect(preview.controlPositionCount == 0)
    }

    @Test func rejectsAnUnrelatedOrTruncatedPreferencesCopy() throws {
        let unrelated = try plist(["AppWindowSize": 20])
        #expect(throws: IceMigrationPreview.Failure.unsupportedPreferences) { try IceMigrationPreview.inspect(unrelated) }
        #expect(throws: IceMigrationPreview.Failure.invalidPreferences) {
            try IceMigrationPreview.inspect(Data("<?xml version".utf8))
        }
    }

    @Test func reconcilesOldControlNamesAndOnlyUsesActualWindowTitlesForCandidates() throws {
        let sections: [[String: Any]] = [
            ["name": "Hidden", "controlItem": ["autosaveName": "Old Divider"]],
            ["name": "Hidden", "controlItem": ["identifier": "Duplicate"]],
            ["name": "Always Hidden", "controlItem": ["identifier": "Duplicate"]],
        ]
        var source: [String: Any] = ["Sections": try JSONSerialization.data(withJSONObject: sections)]
        for name in ["SItem", "Clock", "Vendor Status", "Named Item", "Obscured", "Two Windows"] {
            source["NSStatusItem Preferred Position \(name)"] = 42
        }
        let preview = try IceMigrationPreview.inspect(plist(source))
        let two = window(5, application: "Other", title: "Two Windows", bundle: "org.example.other")
        let current = [
            window(1, application: "Clock App", title: "Clock", bundle: "com.apple.controlcenter"),
            window(2, application: "Ice", title: "Vendor Status", bundle: "com.jordanbaird.Ice"),
            window(3, application: "Example", title: "Named Item", bundle: "org.example.app"),
            window(4, application: "Obscured", title: nil, bundle: "org.example.obscured"),
            two, window(6, application: "Example", title: "Two Windows", bundle: "org.example.app"),
        ]

        let matches = Dictionary(uniqueKeysWithValues: IceLayoutReview.compare(preview.layoutHints, with: current).map { ($0.id, $0.match) })
        #expect(matches["SItem"] == .iceControl(.visible))
        #expect(matches["Old Divider"] == .iceControl(.hidden))
        #expect(matches["Clock"] == .systemItem)
        #expect(matches["Vendor Status"] == .iceItem)
        #expect(matches["Named Item"] == .candidate(application: "Example"))
        #expect(matches["Duplicate"] == .ambiguous)
        #expect(matches["Two Windows"] == .ambiguous)
        #expect(matches["Obscured"] == .missing)
    }

    @Test func boundsTheNumberOfLayoutHintsWhileKeepingThePositionCount() throws {
        let fields = Dictionary(uniqueKeysWithValues: (0..<140).map { ("NSStatusItem Preferred Position name-\($0)", $0) })
        let preview = try IceMigrationPreview.inspect(plist(fields))
        #expect(preview.controlPositionCount == 140)
        #expect(preview.layoutHints.count == 128)
        #expect(preview.issues.contains(.layoutLimit))
    }

    private func window(_ id: UInt32, application: String, title: String?, bundle: String) -> MenuBarTextItem {
        MenuBarTextItem(id: id, pid: Int32(id), appName: application, title: title, bundleID: bundle,
                        displayID: 1, minX: Double(id), ownerStartedAt: Date(timeIntervalSince1970: 1_750_000_000))
    }

    private func plist(_ dictionary: [String: Any]) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: dictionary, format: .binary, options: 0)
    }
}

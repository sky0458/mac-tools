import Foundation
import MacToolsCore
import Testing

struct ScrollApplicationRuleTests {
    @Test func olderDeviceSettingsDecodeWithoutApplicationRules() throws {
        let json = Data(#"{"enabled":true,"mouse":"traditional","trackpad":"natural","mouseHorizontal":"reversed","trackpadStep":{"enabled":true,"lines":3}}"#.utf8)

        let settings = try JSONDecoder().decode(VerticalScrollSettings.self, from: json)

        #expect(settings.applications == nil)
        #expect(settings.mouseHorizontal == .reversed)
        #expect(settings.trackpadStep == DiscreteScrollStep(enabled: true, lines: 3))
    }

    @Test func updatesAndResetsOneApplicationWhilePreservingOtherSettings() throws {
        var settings = VerticalScrollSettings(
            enabled: true, mouse: .reversed, trackpad: .traditional,
            mouseHorizontal: .system, trackpadHorizontal: .natural,
            mouseStep: DiscreteScrollStep(enabled: false, lines: 4),
            trackpadStep: DiscreteScrollStep(enabled: true, lines: 5)
        )
        let original = settings
        let saved = ScrollApplicationRule(
            vertical: .reversed, horizontal: .system,
            step: DiscreteScrollStep(enabled: false, lines: 10), alias: "  编辑器 \n"
        )
        let editorStored = settings.setApplicationRule(saved, for: "com.example.Editor")
        let otherStored = settings.setApplicationRule(.init(vertical: .reversed), for: "com.example.Other")
        #expect(editorStored)
        #expect(otherStored)

        let data = try JSONEncoder().encode(settings)
        let decoded = try JSONDecoder().decode(VerticalScrollSettings.self, from: data)
        let rule = try #require(decoded.applications?["com.example.Editor"])
        let other = try #require(decoded.applications?["com.example.Other"])

        #expect(decoded == settings)
        #expect(rule.vertical.reverses)
        #expect(!rule.effectiveHorizontal.reverses)
        #expect(rule.horizontal == .system)
        #expect(rule.step == saved.step)
        #expect(rule.alias == "编辑器")
        #expect(other.effectiveHorizontal.reverses)
        #expect(other.horizontal == nil)
        #expect(other.step == nil)
        let editorReset = settings.setApplicationRule(.init(), for: "com.example.Editor")
        #expect(editorReset)
        #expect(settings.applications == ["com.example.Other": other])
        let otherReset = settings.setApplicationRule(.init(alias: " \n "), for: "com.example.Other")
        #expect(otherReset)
        #expect(settings == original)
    }

    @Test func preservesExplicitHorizontalAndDisabledStepChoices() {
        var settings = VerticalScrollSettings()
        let explicitHorizontal = ScrollApplicationRule(horizontal: .system)
        let disabledStep = ScrollApplicationRule(step: DiscreteScrollStep(enabled: false, lines: 10))

        let horizontalStored = settings.setApplicationRule(explicitHorizontal, for: "com.example.Horizontal")
        let stepStored = settings.setApplicationRule(disabledStep, for: "com.example.Step")
        #expect(horizontalStored)
        #expect(stepStored)
        #expect(settings.applications?["com.example.Horizontal"] == explicitHorizontal)
        #expect(settings.applications?["com.example.Step"] == disabledStep)
    }

    @Test func limitsNewEntriesButAllowsChangesAndRemovalsAtCapacity() {
        var settings = VerticalScrollSettings()
        let reversed = ScrollApplicationRule(vertical: .reversed)
        for index in 0..<16 {
            let stored = settings.setApplicationRule(reversed, for: "com.example.App\(index)")
            #expect(stored)
        }
        let atCapacity = settings
        let extraStored = settings.setApplicationRule(reversed, for: "com.example.Extra")
        #expect(!extraStored)
        #expect(settings == atCapacity)

        let renamed = ScrollApplicationRule(vertical: .reversed, alias: "常用")
        let renamedStored = settings.setApplicationRule(renamed, for: "com.example.App15")
        #expect(renamedStored)
        #expect(settings.applications?["com.example.App15"] == renamed)
        let reset = settings.setApplicationRule(.init(), for: "com.example.App0")
        let extraStoredAfterReset = settings.setApplicationRule(reversed, for: "com.example.Extra")
        #expect(reset)
        #expect(extraStoredAfterReset)
        #expect(settings.applications?.count == 16)
    }

    @Test func validatesBundleIdentifierWithoutChangingSettingsOnFailure() {
        var settings = VerticalScrollSettings()
        let rule = ScrollApplicationRule(vertical: .reversed)
        let maximumLength = String(repeating: "a", count: 255)
        let longestStored = settings.setApplicationRule(rule, for: maximumLength)
        #expect(longestStored)
        let original = settings

        for invalid in ["", " com.example.App", "com.example.App\t", "\n", maximumLength + "a"] {
            let stored = settings.setApplicationRule(rule, for: invalid)
            #expect(!stored)
            #expect(settings == original)
        }
    }

    @Test func aliasIsTrimmedAndCappedAt64WholeCharacters() throws {
        var settings = VerticalScrollSettings()
        let character = "👩🏽‍💻"
        let alias = " \n" + String(repeating: character, count: 70) + "  "

        let stored = settings.setApplicationRule(.init(alias: alias), for: "com.example.App")
        #expect(stored)
        let saved = try #require(settings.applications?["com.example.App"]?.alias)
        #expect(saved == String(repeating: character, count: 64))
    }
}

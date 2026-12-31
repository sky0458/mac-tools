import Foundation
import MacToolsCore
import Testing

struct ScrollDeviceRuleTests {
    @Test func previousSettingsDecodeWithoutDeviceOverrides() throws {
        let json = Data("""
            {"enabled":true,"mouse":"traditional","trackpad":"natural",
             "mouseHorizontal":"system","applications":{"com.example.Editor":{"vertical":"reversed"}}}
            """.utf8)

        let settings = try JSONDecoder().decode(VerticalScrollSettings.self, from: json)

        #expect(settings.devices == nil)
        #expect(settings.mouseHorizontal == .system)
        #expect(settings.applications?["com.example.Editor"]?.vertical == .reversed)
    }

    @Test func horizontalCanInheritTheClassOrFollowTheDeviceVerticalDirection() {
        let defaults = ScrollDeviceRule()
        let device = ScrollDeviceRule(vertical: .natural)
        let follow = ScrollDeviceRule(vertical: .natural, horizontal: .followVertical)
        let reverse = ScrollDeviceRule(horizontal: .reversed)

        #expect(defaults.effectiveVertical(inheriting: .traditional) == .traditional)
        #expect(device.effectiveVertical(inheriting: .traditional) == .natural)
        #expect(device.effectiveHorizontal(inheriting: .traditional, vertical: .natural) == .traditional)
        #expect(follow.effectiveHorizontal(inheriting: .traditional, vertical: .natural) == .natural)
        #expect(reverse.effectiveHorizontal(inheriting: .natural, vertical: .natural) == .reversed)
        #expect(ScrollDeviceRule(horizontal: .system).effectiveHorizontal(inheriting: .natural, vertical: .natural) == .system)
        #expect(ScrollDeviceRule(horizontal: .natural).effectiveHorizontal(inheriting: .system, vertical: .system) == .natural)
        #expect(ScrollDeviceRule(horizontal: .traditional).effectiveHorizontal(inheriting: .natural, vertical: .natural) == .traditional)
    }

    @Test func savesNormalizesAndResetsAnOverrideWithoutChangingOtherSettings() throws {
        var settings = VerticalScrollSettings(
            enabled: true, mouse: .reversed, mouseHorizontal: .system,
            mouseStep: DiscreteScrollStep(enabled: true, lines: 10),
            applications: ["com.example.Editor": ScrollApplicationRule(vertical: .reversed)]
        )
        let original = settings
        let device = try #require(key())
        let character = "👩🏽‍💻"
        let rule = ScrollDeviceRule(
            vertical: .system, horizontal: .followVertical,
            step: DiscreteScrollStep(enabled: false, lines: 8),
            alias: " \n" + String(repeating: character, count: 70) + "  ",
            reportedName: "  " + String(repeating: "A", count: 70) + " \n"
        )
        let stored = settings.setDeviceRule(rule, for: device)
        #expect(stored)

        let json = try JSONEncoder().encode(settings)
        let decoded = try JSONDecoder().decode(VerticalScrollSettings.self, from: json)
        let saved = try #require(decoded.devices?[device])
        #expect(decoded == settings)
        #expect(saved.vertical == .system)
        #expect(saved.horizontal == .followVertical)
        #expect(saved.step == rule.step)
        #expect(saved.alias == String(repeating: character, count: 64))
        #expect(saved.reportedName == String(repeating: "A", count: 64))

        let reset = settings.setDeviceRule(.init(alias: " \n ", reportedName: "Mouse"), for: device)
        #expect(reset)
        #expect(settings == original)
    }

    @Test func rejectsNewEntriesAtCapacityAndInvalidKeysWithoutChangingSettings() throws {
        var settings = VerticalScrollSettings()
        let reversed = ScrollDeviceRule(vertical: .reversed)
        for product in 1...16 {
            let device = try #require(key(productID: product))
            let stored = settings.setDeviceRule(reversed, for: device)
            #expect(stored)
        }
        let before = settings
        let extra = try #require(key(productID: 17))
        for rejected in [extra, "", " leading", "trailing ", String(repeating: "a", count: 256)] {
            let stored = settings.setDeviceRule(reversed, for: rejected)
            #expect(!stored)
            #expect(settings == before)
        }

        let first = try #require(key(productID: 1))
        let updated = ScrollDeviceRule(step: DiscreteScrollStep(enabled: false, lines: 3))
        let didUpdate = settings.setDeviceRule(updated, for: first)
        #expect(didUpdate)
        #expect(settings.devices?[first] == updated)
        let removed = settings.setDeviceRule(.init(), for: first)
        let inserted = settings.setDeviceRule(reversed, for: extra)
        #expect(removed)
        #expect(inserted)
        #expect(settings.devices?.count == 16)
    }

    @Test func devicesWithTheSameModelShareOnlyWhenTheirIdentityMatches() throws {
        let shared = try #require(key())
        #expect(shared == key(transport: " usb ", productName: "Other product label"))
        #expect(shared != key(kind: .trackpad))
        #expect(shared != key(transport: "Bluetooth"))
        #expect(shared != key(productID: 8))
        #expect(shared != key(vendorID: 40))

        let digest = String(repeating: "A", count: 64)
        let serialized = try #require(key(serialDigest: digest))
        #expect(serialized == key(serialDigest: digest.lowercased()))
        #expect(serialized != shared)
        #expect(serialized != key(serialDigest: String(repeating: "b", count: 64)))
    }

    @Test func normalizedNameFallbackDoesNotCollideOnSeparators() throws {
        let named = try #require(key(vendorID: nil, productID: nil, productName: "  Café   Mouse "))
        #expect(named == key(vendorID: 0, productID: 4, productName: "cafe\u{301} mouse"))
        #expect(named != key(vendorID: nil, productID: nil, productName: "Other Mouse"))
        let escaped = try #require(key(vendorID: nil, productID: nil, productName: "Mouse|One"))
        #expect(escaped != key(vendorID: nil, productID: nil, productName: "Mouse%7COne"))
    }

    @Test func rejectsUnverifiedModelMalformedDigestAndOverlongKey() {
        #expect(key(vendorID: nil, productID: 2) == nil)
        #expect(key(vendorID: 65_536, productID: 2, productName: "  ") == nil)
        #expect(key(serialDigest: "") == nil)
        #expect(key(serialDigest: "raw-serial-A1B2") == nil)
        #expect(key(serialDigest: String(repeating: "g", count: 64)) == nil)
        #expect(key(vendorID: nil, productID: nil, productName: String(repeating: "a", count: 255)) == nil)
    }

    private func key(
        kind: ScrollDeviceKind = .mouse,
        transport: String? = "USB",
        vendorID: Int? = 20,
        productID: Int? = 7,
        serialDigest: String? = nil,
        productName: String? = nil
    ) -> String? {
        ScrollDeviceIdentity.key(kind: kind, transport: transport, vendorID: vendorID,
                                 productID: productID, serialDigest: serialDigest, productName: productName)
    }
}

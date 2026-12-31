import Foundation
import MacToolsCore
import Testing

struct LocalKeyboardSelectionTests {
    @Test func decodesCurrentTransportNamesAndPreservesUnsignedIdentifiers() throws {
        let json = Data("""
            [{"id":9223372036854775808,"name":"Desk Keyboard","transport":"USB"},
             {"id":2,"name":"Travel Keyboard","transport":"Bluetooth"}]
            """.utf8)

        let devices = try JSONDecoder().decode([LocalKeyboardDevice].self, from: json)
        let encoded = try JSONEncoder().encode(devices)

        #expect(devices.count == 2)
        #expect(devices.first?.id == 9_223_372_036_854_775_808)
        #expect(devices.first?.transport == .usb)
        #expect(devices.last?.transport == .bluetooth)
        #expect(try JSONDecoder().decode([LocalKeyboardDevice].self, from: encoded) == devices)
    }

    @Test func rejectsZeroIdsAndBlankLabels() {
        #expect(LocalKeyboardDevice(id: 0, name: "Keyboard", transport: .usb) == nil)
        #expect(LocalKeyboardDevice(id: 1, name: " \n ", transport: .usb) == nil)
        let zeroID = Data(#"{"id":0,"name":"Keyboard","transport":"USB"}"#.utf8)
        let unsupported = Data(#"{"id":1,"name":"Keyboard","transport":"Virtual"}"#.utf8)

        #expect(throws: DecodingError.self) { try JSONDecoder().decode(LocalKeyboardDevice.self, from: zeroID) }
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(LocalKeyboardDevice.self, from: unsupported) }
    }

    @Test func omitsEveryDuplicateIdAndDuplicateLabelWithinTransport() throws {
        let firstID = try device(1, "First", .usb)
        let reusedID = try device(1, "Other", .bluetooth)
        let firstLabel = try device(2, "Desk Keyboard", .usb)
        let duplicateLabel = try device(3, "  desk KEYBOARD  ", .usb)
        let differentTransport = try device(4, "desk keyboard", .bluetooth)
        let unique = try device(5, "Another Keyboard", .usb)
        var selection = LocalKeyboardSelection()

        selection.replace(with: [firstID, reusedID, firstLabel, duplicateLabel, differentTransport, unique])
        #expect(selection.devices == [differentTransport, unique])
        selection.select(firstID.id)
        #expect(selection.selected == nil)
        selection.select(firstLabel.id)
        #expect(selection.selected == nil)
    }

    @Test func retainsAnExactMatchingSelectionAcrossInventoryReordering() throws {
        let desk = try device(2, "Desk Keyboard", .usb)
        let travel = try device(4, "Travel Keyboard", .bluetooth)
        var selection = LocalKeyboardSelection()

        selection.replace(with: [desk, travel])
        selection.select(desk.id)
        selection.replace(with: [travel, desk])
        #expect(selection.selected == desk)
        selection.select(nil)
        #expect(selection.selected == nil)
    }

    @Test func clearsSelectionWhenAServiceIdChangesIdentityOrBecomesAmbiguous() throws {
        let original = try device(2, "Desk Keyboard", .usb)
        let renamed = try device(2, "desk keyboard", .usb)
        let switchedTransport = try device(2, "Desk Keyboard", .bluetooth)
        let sameLabel = try device(3, "Desk Keyboard", .usb)
        var selection = LocalKeyboardSelection()

        for changed in [[renamed], [switchedTransport], [original, sameLabel]] {
            selection.replace(with: [original])
            selection.select(original.id)
            #expect(selection.selected == original)
            selection.replace(with: changed)
            #expect(selection.selected == nil)
        }
    }

    @Test func disappearanceOrAnUnknownIdDoesNotKeepOrRecreateASelection() throws {
        let keyboard = try device(2, "Desk Keyboard", .usb)
        var selection = LocalKeyboardSelection()

        selection.replace(with: [keyboard])
        selection.select(keyboard.id)
        selection.replace(with: [])
        #expect(selection.selected == nil)
        selection.replace(with: [keyboard])
        #expect(selection.selected == nil)
        selection.select(keyboard.id)
        selection.select(999)
        #expect(selection.selected == nil)
    }

    private func device(
        _ id: UInt64, _ name: String, _ transport: LocalKeyboardDevice.Transport
    ) throws -> LocalKeyboardDevice {
        try #require(LocalKeyboardDevice(id: id, name: name, transport: transport))
    }
}

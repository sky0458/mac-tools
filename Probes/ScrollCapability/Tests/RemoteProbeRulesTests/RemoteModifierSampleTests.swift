import RemoteProbeRules
import Testing

struct RemoteModifierSampleTests {
    private let option = ModifierSnapshot(control: false, option: true, command: false)
    private let clear = ModifierSnapshot(control: false, option: false, command: false)

    @Test func projectsOptionCommandAndKeepsControl() {
        let received = ModifierSnapshot(control: true, option: true, command: false)
        #expect(received.projected == ModifierSnapshot(control: true, option: false, command: true))
        #expect(received.projected.projected == received)
    }

    @Test func countsHeldOptionActionsWithoutReplacingTheLastEdge() {
        var sample = RemoteModifierSample()
        sample.observe(.flagsChanged, modifiers: option)
        sample.observe(.otherKey, modifiers: clear)
        sample.observe(.tab, modifiers: option)
        sample.observe(.tab, modifiers: option)
        sample.observe(.c, modifiers: option)
        sample.observe(.drag, modifiers: option)
        #expect(sample.latest == option)
        #expect(sample.modifierChanges == 1)
        #expect(sample.optionTabCount == 2)
        #expect(sample.optionCCount == 1)
        #expect(sample.pointerWithOption == 1)
        sample.observe(.flagsChanged, modifiers: clear)
        #expect(sample.latest == clear)
    }
}

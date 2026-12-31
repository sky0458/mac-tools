import Foundation
import MacToolsCore
import Testing

struct ScrollAxisSettingsTests {
    @Test func previousSettingsDecodeWithHorizontalFollowingVerticalAndDefaultSteps() throws {
        let json = Data(#"{"enabled":true,"mouse":"reversed","trackpad":"natural"}"#.utf8)

        let settings = try JSONDecoder().decode(VerticalScrollSettings.self, from: json)

        #expect(settings == VerticalScrollSettings(enabled: true, mouse: .reversed, trackpad: .natural))
        #expect((settings.mouseHorizontal ?? settings.mouse).reverses(systemIsNatural: true))
        #expect(!(settings.trackpadHorizontal ?? settings.trackpad).reverses(systemIsNatural: true))
        #expect(settings.mouseStep == nil)
        #expect(settings.trackpadStep == nil)
        #expect(settings.effectiveMouseStep == DiscreteScrollStep(enabled: true, lines: 3))
        #expect(settings.effectiveTrackpadStep == DiscreteScrollStep(enabled: false, lines: 3))
    }

    @Test func horizontalOverridesAndStepChoicesRoundTripIndependently() throws {
        let original = VerticalScrollSettings(
            enabled: true,
            mouse: .traditional,
            trackpad: .system,
            mouseHorizontal: .system,
            trackpadHorizontal: .reversed,
            mouseStep: DiscreteScrollStep(enabled: true, lines: 3),
            trackpadStep: DiscreteScrollStep(enabled: false, lines: 30)
        )

        let data = try JSONEncoder().encode(original)
        let settings = try JSONDecoder().decode(VerticalScrollSettings.self, from: data)

        #expect(settings == original)
        #expect(settings.mouse.reverses(systemIsNatural: true))
        #expect(!(settings.mouseHorizontal ?? settings.mouse).reverses(systemIsNatural: true))
        #expect(!settings.trackpad.reverses(systemIsNatural: true))
        #expect((settings.trackpadHorizontal ?? settings.trackpad).reverses(systemIsNatural: true))
    }

    @Test func discreteStepPreservesOrReversesSignExactlyOnce() {
        let step = DiscreteScrollStep(enabled: true, lines: 3)

        #expect(step.lineOverride(for: 1, continuous: false, reverse: false) == 3)
        #expect(step.lineOverride(for: -1, continuous: false, reverse: false) == -3)
        #expect(step.lineOverride(for: 1, continuous: false, reverse: true) == -3)
        #expect(step.lineOverride(for: -1, continuous: false, reverse: true) == 3)
    }

    @Test func discreteStepSupportsBothBoundsAndRejectsOutOfRangeValues() {
        let minimum = DiscreteScrollStep(enabled: true, lines: 1)
        let maximum = DiscreteScrollStep(enabled: true, lines: 30)

        #expect(minimum.lineOverride(for: 1, continuous: false, reverse: false) == 1)
        #expect(maximum.lineOverride(for: -1, continuous: false, reverse: true) == 30)
        for length in [-1, 0, 31, .max] {
            let step = DiscreteScrollStep(enabled: true, lines: length)
            #expect(step.lineOverride(for: 1, continuous: false, reverse: false) == nil)
        }
    }

    @Test func stepDoesNotOverrideContinuousOrOtherDiscreteDeltas() {
        let disabled = DiscreteScrollStep(enabled: false, lines: 3)
        let active = DiscreteScrollStep(enabled: true, lines: 3)
        let otherDeltas: [Int64] = [.min, -2, 0, 2, .max]

        #expect(disabled.lineOverride(for: 1, continuous: false, reverse: true) == nil)
        #expect(active.lineOverride(for: -1, continuous: true, reverse: true) == nil)
        for current in otherDeltas {
            #expect(active.lineOverride(for: current, continuous: false, reverse: true) == nil)
        }
    }
}

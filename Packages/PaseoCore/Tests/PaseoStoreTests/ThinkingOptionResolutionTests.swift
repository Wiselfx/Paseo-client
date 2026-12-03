import PaseoProtocol
import Testing

@testable import PaseoStore

/// Upstream `includeResolvedThinkingOption` (`composer/agent-controls/utils.ts`): the agent's
/// resolved level joins its model's list when the model leaves it out, once, at the end.
struct ThinkingOptionResolutionTests {
    private static func option(_ id: String) -> ProviderThinkingOption {
        ProviderThinkingOption(id: id, label: "Level \(id)")
    }

    @Test func missingIdIsAppendedOnceWithAFormattedLabel() {
        let options = [Self.option("low"), Self.option("medium"), Self.option("high")]
        let resolved = ThinkingOptionResolution.thinkingOptions(options, including: "extra-high")
        #expect(resolved.map(\.id) == ["low", "medium", "high", "extra-high"])
        #expect(resolved.last?.label == "Extra high")
        #expect(resolved.count == options.count + 1)
    }

    @Test func presentIdLeavesTheListUntouched() {
        let options = [Self.option("low"), Self.option("high")]
        let resolved = ThinkingOptionResolution.thinkingOptions(options, including: "high")
        #expect(resolved == options)
    }

    @Test func nilOrEmptyListIsUnchanged() {
        #expect(ThinkingOptionResolution.thinkingOptions([], including: "high").isEmpty)
        let options = [Self.option("low")]
        #expect(ThinkingOptionResolution.thinkingOptions([], including: nil).isEmpty)
        #expect(ThinkingOptionResolution.thinkingOptions(options, including: nil) == options)
    }

    @Test func emptyIdIsNotAdded() {
        let options = [Self.option("low")]
        #expect(ThinkingOptionResolution.thinkingOptions(options, including: "") == options)
    }

    @Test func orderIsPreserved() {
        let options = [Self.option("max"), Self.option("low"), Self.option("medium")]
        let resolved = ThinkingOptionResolution.thinkingOptions(options, including: "minimal")
        #expect(resolved.map(\.id) == ["max", "low", "medium", "minimal"])
    }

    @Test func appendingTwiceDoesNotDuplicate() {
        let options = [Self.option("low")]
        let once = ThinkingOptionResolution.thinkingOptions(options, including: "high")
        let twice = ThinkingOptionResolution.thinkingOptions(once, including: "high")
        #expect(twice.map(\.id) == ["low", "high"])
    }
}

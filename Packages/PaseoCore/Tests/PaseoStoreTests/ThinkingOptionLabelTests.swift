import PaseoProtocol
import Testing

@testable import PaseoStore

/// Upstream `formatThinkingOptionLabel` (`composer/agent-controls/labels.ts`): the compact
/// `xhigh` effort id becomes "Extra high", every other label is split into words and sentence
/// cased.
struct ThinkingOptionLabelTests {
    @Test func compactExtraHighIdsBecomeUpstreamsLabel() {
        #expect(ThinkingOptionLabel.format(id: "xhigh") == "Extra high")
        #expect(ThinkingOptionLabel.format(id: "extrahigh") == "Extra high")
        #expect(ThinkingOptionLabel.format(id: "extra_high") == "Extra high")
        #expect(ThinkingOptionLabel.format(id: "extra-high") == "Extra high")
        #expect(ThinkingOptionLabel.format(id: "XHigh", label: "XHigh") == "Extra high")
    }

    @Test func simpleIdsAreSentenceCased() {
        #expect(ThinkingOptionLabel.format(id: "max") == "Max")
        #expect(ThinkingOptionLabel.format(id: "LOW") == "Low")
    }

    @Test func separatorsAndCamelCaseBecomeSpaces() {
        #expect(ThinkingOptionLabel.format(id: "very-low") == "Very low")
        #expect(ThinkingOptionLabel.format(id: "veryLow") == "Very low")
        #expect(ThinkingOptionLabel.format(id: "XMLParser") == "Xml parser")
    }

    @Test func suppliedLabelWins() {
        #expect(ThinkingOptionLabel.format(id: "high", label: "High effort") == "High effort")
        #expect(ThinkingOptionLabel.format(id: "high", label: "HIGH EFFORT") == "High effort")
    }

    @Test func emptyInputStaysEmpty() {
        #expect(ThinkingOptionLabel.format(id: "", label: nil) == "")
    }
}

import Testing

@testable import PaseoUI

/// dc66f296da: only a draft that still holds something asks before it is left.
@Suite struct DraftLeaveDecisionTests {
    @Test func anEmptyDraftLeavesWithoutAPrompt() {
        #expect(DraftLeaveDecision(hasContent: false, isSent: false) == .proceed)
    }

    @Test func aDraftWithContentAsksFirst() {
        #expect(DraftLeaveDecision(hasContent: true, isSent: false) == .prompt)
    }

    @Test func aSentDraftLeavesWithoutAPrompt() {
        #expect(DraftLeaveDecision(hasContent: true, isSent: true) == .proceed)
    }
}

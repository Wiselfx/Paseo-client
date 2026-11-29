import Foundation
import PaseoStore
import Testing

@testable import PaseoUI

/// CP21: the cases of upstream `packages/app/src/composer/recall.test.ts` against
/// `packages/app/src/composer/recall.ts`, plus the sent-message selection from
/// `packages/app/src/stores/session-store.test.ts`.
struct ComposerRecallTests {
    /// Newest first, like `sentMessages(in:)`.
    private let sent = ["add tests", "fix the auth bug"]

    /// Drives recall the way the composer does: each returned text becomes the composer text,
    /// with the caret at its end.
    private final class Driver {
        let recall = ComposerRecall()
        var text = ""
        private let sent: [String]

        init(sent: [String]) {
            self.sent = sent
        }

        func press(
            _ key: ComposerRecall.KeyPress.Key, caret: Int? = nil, hasModifier: Bool = false
        ) -> String? {
            let press = ComposerRecall.KeyPress(
                key: key, text: text, caret: caret ?? (text as NSString).length,
                hasModifier: hasModifier)
            let result = recall.handleKeyPress(press, sentMessages: { self.sent })
            if let result { text = result }
            return result
        }
    }

    @Test func walksBackThroughSentMessagesAndForwardToAnEmptyComposer() {
        let composer = Driver(sent: sent)

        #expect(composer.press(.up) == "add tests")
        #expect(composer.press(.up) == "fix the auth bug")
        #expect(composer.press(.down) == "add tests")
        #expect(composer.press(.down) == "")
        #expect(composer.recall.isShowing(composer.text) == false)
    }

    @Test func leavesTheCaretPastTheOldestMessage() {
        let composer = Driver(sent: sent)
        _ = composer.press(.up)
        _ = composer.press(.up)

        #expect(composer.press(.up) == nil)
        #expect(composer.text == "fix the auth bug")
    }

    @Test func onlyStartsFromAnEmptyComposer() {
        let composer = Driver(sent: sent)
        composer.text = "half written"

        #expect(composer.press(.up) == nil)
        #expect(composer.press(.down) == nil)
    }

    @Test func ignoresDownFromEmptyAndUpWithNoHistory() {
        #expect(Driver(sent: sent).press(.down) == nil)
        #expect(Driver(sent: []).press(.up) == nil)
    }

    @Test func handsTheArrowsBackOnceTheRecalledMessageIsEdited() {
        let composer = Driver(sent: sent)
        _ = composer.press(.up)
        composer.text = "add tests for login"

        #expect(composer.recall.isShowing(composer.text) == false)
        #expect(composer.press(.up) == nil)
        #expect(composer.press(.down) == nil)
    }

    @Test func movesBetweenLinesOfAMultiLineMessageBeforeChangingMessage() {
        let composer = Driver(sent: ["first line\nsecond line", "older"])
        _ = composer.press(.up)

        #expect(composer.press(.up, caret: "first line\nsec".utf16.count) == nil)
        #expect(composer.press(.up, caret: 3) == "older")
        #expect(composer.press(.down) == "first line\nsecond line")
        #expect(composer.press(.down, caret: 3) == nil)
        #expect(composer.press(.down) == "")
    }

    @Test func ignoresModifiedArrows() {
        let composer = Driver(sent: sent)

        #expect(composer.press(.up, hasModifier: true) == nil)
        _ = composer.press(.up)
        #expect(composer.press(.up, hasModifier: true) == nil)
        #expect(composer.text == "add tests")
    }

    @Test func listsSentMessagesNewestFirstWithoutBlankOnesOrBackToBackRepeats() {
        let rows = [
            userRow("fix the auth bug"),
            userRow("add tests"),
            userRow("add tests"),
            userRow("  "),
            TimelineRow(
                id: "assistant", turnId: nil, item: .assistantMessage(.init(text: "hello")),
                timestamp: "", seqStart: 5, seqEnd: 5),
            // An agent-sourced prompt, projected to a user message by presentation: not ours.
            TimelineRow(
                id: "agent", turnId: nil,
                item: .userMessage(
                    .init(
                        text: "from another agent",
                        sender: .init(id: "sender"))),
                timestamp: "", seqStart: 6, seqEnd: 6),
            userRow("refactor the wrong module"),
        ]

        #expect(
            ComposerRecall.sentMessages(in: rows)
                == ["refactor the wrong module", "add tests", "fix the auth bug"])
        #expect(ComposerRecall.sentMessages(in: []) == [])
    }

    private func userRow(_ text: String) -> TimelineRow {
        TimelineRow(
            id: text, turnId: nil, item: .userMessage(.init(text: text)), timestamp: "",
            seqStart: 0, seqEnd: 0)
    }
}

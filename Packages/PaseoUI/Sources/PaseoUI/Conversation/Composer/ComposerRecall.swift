import Foundation
import PaseoStore

/// Up/Down recall of the messages already sent to an agent from an empty composer, like a
/// shell's history (CP21).
///
/// Upstream: `packages/app/src/composer/recall.ts` (`ComposerRecall`), driven from
/// `packages/app/src/composer/index.tsx` `handleCommandKeyPress`; tests in
/// `packages/app/src/composer/recall.test.ts`. History is read from the loaded timeline on the
/// key press, not kept in a separate store, so it follows rewinds, reloads and other devices and
/// costs nothing while a turn streams (commit 6f07b0de4). A message stays recalled only while
/// the composer still holds its exact text; the first edit hands the arrows back to the caret.
final class ComposerRecall {
    /// One Up/Down press as the field sees it (upstream `ComposerKeyPressEvent`, narrowed to
    /// what recall reads). The field offers only a collapsed selection, so `caret` is the caret.
    struct KeyPress {
        enum Key: Equatable {
            case up, down
        }

        let key: Key
        let text: String
        /// UTF-16 caret location, as `UITextView.selectedRange.location`.
        let caret: Int
        /// Shift, Alt, Ctrl or Cmd was held (`ComposerKeyPressEvent.hasModifier`).
        let hasModifier: Bool
    }

    private struct Recalled {
        let index: Int
        let text: String
    }

    private var recalled: Recalled?

    /// True while the composer shows a recalled message the user has not edited. The slash and
    /// mention menus stay shut while it holds, so a recalled `/command` is sent as it was and
    /// Enter does not pick a menu row (upstream `ComposerAutocompleteBinding`).
    func isShowing(_ text: String) -> Bool {
        recalled?.text == text
    }

    /// The text the composer should show for this press, or nil to leave the key to the field.
    /// `sentMessages` is newest first and is only read for presses recall acts on.
    func handleKeyPress(
        _ press: KeyPress, sentMessages: () -> [String]
    ) -> String? {
        if press.hasModifier { return nil }
        let recalled = isShowing(press.text) ? self.recalled : nil
        guard let recalled else {
            self.recalled = nil
            guard press.key == .up, press.text.isEmpty else { return nil }
            return show(sentMessages(), at: 0)
        }
        switch press.key {
        case .up:
            // The caret walks the message's own lines first, like any text view.
            guard isCaretOnFirstLine(press.text, caret: press.caret) else { return nil }
            return show(sentMessages(), at: recalled.index + 1)
        case .down:
            guard isCaretOnLastLine(press.text, caret: press.caret) else { return nil }
            if recalled.index == 0 {
                self.recalled = nil
                return ""
            }
            return show(sentMessages(), at: recalled.index - 1)
        }
    }

    private func show(_ messages: [String], at index: Int) -> String? {
        guard messages.indices.contains(index) else { return nil }
        let text = messages[index]
        recalled = Recalled(index: index, text: text)
        return text
    }

    /// Text of the loaded user messages, newest first, with back-to-back repeats collapsed.
    /// Upstream `selectAgentSentMessages` (`packages/app/src/stores/session-store.ts`): over the
    /// loaded tail and live head, skipping anything that is not a user message or is only
    /// whitespace. Our timeline keeps the same rows oldest first, live and pending ones merged in.
    ///
    /// A message our presentation projected from an agent-sourced tool call carries a `sender`
    /// (`TimelineState.presentedItem`); upstream's arrays still hold it as a tool call, so keep
    /// those out: recall is the user's own messages, not another agent's prompts.
    static func sentMessages(in rows: [TimelineRow]) -> [String] {
        var messages: [String] = []
        for row in rows.reversed() {
            guard case .userMessage(let message) = row.item, message.sender == nil,
                !message.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else { continue }
            if messages.last == message.text { continue }
            messages.append(message.text)
        }
        return messages
    }
}

private func isCaretOnFirstLine(_ text: String, caret: Int) -> Bool {
    !substring(of: text, before: caret).contains("\n")
}

private func isCaretOnLastLine(_ text: String, caret: Int) -> Bool {
    !substring(of: text, from: caret).contains("\n")
}

/// The slice upstream takes with `text.slice(0, caret)` / `text.slice(caret)`. The caret is in
/// UTF-16 code units (what UIKit reports), clamped to the text.
private func substring(of text: String, before caret: Int) -> String {
    let whole = text as NSString
    return whole.substring(to: min(max(caret, 0), whole.length))
}

private func substring(of text: String, from caret: Int) -> String {
    let whole = text as NSString
    return whole.substring(from: min(max(caret, 0), whole.length))
}

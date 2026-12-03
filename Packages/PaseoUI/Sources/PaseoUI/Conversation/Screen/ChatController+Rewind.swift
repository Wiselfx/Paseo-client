#if canImport(UIKit)
import Observation
import PaseoStore
import SwiftUI
import UIKit

extension ChatController {
    // MARK: Rewind

    /// Runs the confirmed rewind. One confirm in flight at a time; the rewind items stay locked
    /// until it settles (upstream `use-rewind-agent-mutation.ts`, `rewind-menu.tsx`).
    func performPendingRewind(_ rewind: PendingRewind) {
        guard !rewindInFlight else { return }
        rewindInFlight = true
        refreshAvailability()
        // Read before the rewind truncates the timeline (upstream passes the message text).
        let rewoundText = userMessageText(messageId: rewind.messageId)
        Task { [weak self] in
            guard let self else { return }
            let failure = await self.store.rewind(toMessageId: rewind.messageId, scope: rewind.scope)
            self.rewindInFlight = false
            self.refreshAvailability()
            if let failure {
                self.showToast(failure)
            } else {
                // Upstream composer-restore.tsx:17-25 and use-rewind-agent-mutation.ts:52-55:
                // a conversation rewind puts the rewound text back into an empty composer.
                let rewritesConversation = rewind.scope == .conversation || rewind.scope == .both
                if rewritesConversation, self.store.draft.isEmpty, let rewoundText {
                    self.store.draft = rewoundText
                }
                // The timeline is truncated away from the rewound point; resume tail-follow.
                self.anchoringToAnswer = false
                self.isFollowing = true
            }
        }
    }

    /// The text of the user message `messageId`, from the timeline as it stands.
    private func userMessageText(messageId: String) -> String? {
        for row in store.timeline.rows {
            if case .userMessage(let message) = row.item, message.messageId == messageId {
                return message.text
            }
        }
        return nil
    }

}
#endif

#if canImport(UIKit)
import Observation
import PaseoStore
import SwiftUI
import UIKit

extension ChatController {
    // MARK: Outline and end-of-transcript requests

    /// The chat outline: the daemon's prompt index when the host serves it (the whole
    /// conversation, loaded or not), otherwise the loaded turns. Never pages history in.
    var outlineItems: [ChatOutlineItem] {
        let outline = store.promptOutline
        let key: OutlineMemoKey
        if outline.isSupported, !outline.prompts.isEmpty {
            key = OutlineMemoKey(
                indexed: true, epoch: outline.epoch ?? "", count: outline.prompts.count,
                firstId: nil, lastId: nil, lastPromptSeq: outline.prompts.last?.seq)
        } else {
            let turns = store.turns
            key = OutlineMemoKey(
                indexed: false, epoch: store.timeline.epoch ?? "", count: turns.count,
                firstId: turns.first?.id, lastId: turns.last?.id,
                lastPromptSeq: turns.last?.userMessage?.seqStart)
        }
        if let outlineMemoKey, outlineMemoKey == key { return outlineMemoItems }
        let items: [ChatOutlineItem]
        if key.indexed {
            items = outline.prompts.map { ChatOutlineItem(seq: $0.seq, preview: $0.preview) }
        } else {
            items = store.turns.compactMap { turn in
                guard let row = turn.userMessage, case .userMessage(let message) = row.item else {
                    return nil
                }
                return ChatOutlineItem(
                    seq: row.seqStart, preview: PromptOutline.previewText(message.text))
            }
        }
        outlineMemoKey = key
        outlineMemoItems = items
        return items
    }

    /// "Jump to message…" is offered once the conversation has enough prompts for the rail.
    var outlineAvailable: Bool {
        outlineItems.count >= ChatOutlineRail.minimumPrompts
    }

    /// The newest prompt's sequence, without building the outline. The reading-position report
    /// runs during a scroll, so it must not map every turn into a list (R-1); this stops at the
    /// first (newest) turn that carries a user message.
    var lastPromptSeq: Int? {
        if store.promptOutline.isSupported, let last = store.promptOutline.prompts.last {
            return last.seq
        }
        for turn in store.turns.reversed() {
            guard let row = turn.userMessage, case .userMessage = row.item else { continue }
            return row.seqStart
        }
        return nil
    }

    func requestEndScroll() {
        endScrollRequest += 1
    }

    /// "Back to the end" (D1 §3): follow comes back at once and the transcript glides there, so
    /// the button leaves the screen on touch-down instead of fading out under the finger.
    func returnToEnd() {
        anchoringToAnswer = false
        isFollowing = true
        backToEnd.returnedToEnd()
        jumpToEndRequest += 1
    }

    func dismissKeyboard() {
        dismissKeyboardRequest += 1
    }
}
#endif

#if canImport(UIKit)
import PaseoStore
import SwiftUI
import UIKit

/// A row that stays in the chat while the work is folded: a message you sent mid-turn
/// (`ClaudeMidTurnBubble`), a compaction marker (`ClaudeCompactionMarker`, the same marker
/// `ClaudeNoticeRow` draws in place), or a spoken message the turn's last reply did not fold
/// away (`SpeakMessageRow`). Upstream keeps these visible (`turn-collapse/model.ts:102`).
struct ClaudeVisibleRow: View {
    let row: TimelineRow
    var highlightedSeq: Int?

    var body: some View {
        if case .compaction(let status, let trigger, let preTokens) = row.item {
            ClaudeCompactionMarker(status: status, trigger: trigger, preTokens: preTokens)
                .rowAnchor(row.seqEnd)
                .background { FindWash(highlighted: highlightedSeq == row.seqEnd) }
        } else if case .providerSwitch(let item) = row.item {
            // A switch marker stays visible while the turn collapses, like a compaction.
            ProviderSwitchMarker(item: item)
                .rowAnchor(row.seqEnd)
                .background { FindWash(highlighted: highlightedSeq == row.seqEnd) }
        } else if case .toolCall(let call) = row.item, let text = call.spokenText {
            SpeakMessageRow(message: text)
                .rowAnchor(row.seqEnd)
                .background { FindWash(highlighted: highlightedSeq == row.seqEnd) }
        } else {
            ClaudeMidTurnBubble(row: row, highlightedSeq: highlightedSeq)
        }
    }
}
#endif

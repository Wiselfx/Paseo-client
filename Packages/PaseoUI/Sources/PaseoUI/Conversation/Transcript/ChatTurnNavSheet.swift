#if canImport(UIKit)
import Foundation
import PaseoStore
import SwiftUI

/// U5: "Jump to message" — the chat outline's prompts, every one of them.
///
/// The list is the daemon's index for the whole conversation (UX spec §4.3), so opening the sheet
/// never pages history in: choosing an unloaded prompt fetches just its window.
struct ChatTurnNavSheet: View {
    let store: ConversationStore
    let items: [ChatOutlineItem]
    let activeSeq: Int?
    let onJump: (Int) -> Void

    @Environment(\.dismiss) private var dismiss

    /// The row's badge side, scaled exactly as `ChatTurnNavRow` scales it, so the divider stays
    /// under the prompt text at every text size (16 leading + badge + 12 spacing).
    @ScaledMetric(relativeTo: .callout) private var badge: CGFloat = 32

    private var dividerInset: CGFloat { 16 + badge + 12 }

    var body: some View {
        SheetScaffold("Jump to message", detents: .mediumLarge) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(items.enumerated(), id: \.element.id) { index, item in
                        // One top-level view per element: the row and its divider stay together,
                        // so the lazy stack never has to discover a variable row shape.
                        VStack(spacing: 0) {
                            ChatTurnNavRow(
                                number: index + 1, item: item, isCurrent: item.seq == activeSeq
                            ) { select(item) }
                            if item.id != items.last?.id {
                                ClaudeDivider().padding(.leading, dividerInset)
                            }
                        }
                    }
                    if store.promptOutline.isLoading {
                        ProgressView()
                            .controlSize(.small)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .accessibilityLabel("Loading earlier messages")
                    }
                }
                .padding(.vertical, 4)
            }
        }
        .task { store.promptOutline.refresh(timelineEpoch: store.timeline.epoch) }
    }

    private func select(_ item: ChatOutlineItem) {
        onJump(item.seq)
        dismiss()
    }
}
#endif

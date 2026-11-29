#if canImport(UIKit)
import Observation
import SwiftUI

/// Which long prompts of one conversation the reader opened past the preview.
///
/// It lives with the conversation rather than the cell: a recycled cell, or a row that remounts when
/// it scrolls back into view, paints the choice the reader made (upstream
/// `components/user-message/expansion.ts`). Rows are keyed by their timeline `seqEnd`, a pending
/// prompt included.
@MainActor @Observable final class PromptExpansion {
    private var expanded: Set<Int> = []

    func isExpanded(_ itemID: Int) -> Bool {
        expanded.contains(itemID)
    }

    func toggle(_ itemID: Int) {
        if expanded.contains(itemID) {
            expanded.remove(itemID)
        } else {
            expanded.insert(itemID)
        }
    }
}

extension EnvironmentValues {
    /// The open conversation's long-prompt choices; nil off the transcript (the draft screen).
    @Entry var promptExpansion: PromptExpansion?
}
#endif

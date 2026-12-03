#if canImport(UIKit)
import SwiftUI

/// The workspace diff-stat track (`app/src/composer/diff-stat-pill.tsx`): the working tree's
/// `+N −N`, opening the Changes page. It appears only when the workspace has a change to show.
struct WorkspaceDiffTrackPill: View {
    let additions: Int
    let deletions: Int
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            ComposerTrackChip(content:
                HStack(spacing: Space.sm) {
                    Image(systemName: "plus.forwardslash.minus")
                        .font(.glyph(.small, weight: .medium))
                        .accessibilityHidden(true)
                    // Compact counts: "+133,900 −18,800" would widen the pill and push the strip.
                    DiffStat(added: additions, removed: deletions, compact: true)
                })
        }
        .buttonStyle(PaseoCardButtonStyle(reduceMotion: reduceMotion))
        .transition(.opacity)
        .accessibilityIdentifier("composer.diffStat")
        .accessibilityLabel("Workspace changes: \(additions) added, \(deletions) removed")
        .accessibilityHint("Opens the Changes page")
    }
}
#endif

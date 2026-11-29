#if canImport(UIKit)
import SwiftUI

/// The workspace diff-stat track (`app/src/composer/diff-stat-pill.tsx`): the working tree's
/// `+N −N`, opening the Changes page. It appears only when the workspace has a change to show.
struct WorkspaceDiffTrackPill: View {
    let additions: Int
    let deletions: Int
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ComposerTrackChip(content:
                HStack(spacing: 7) {
                    Image(systemName: "plus.forwardslash.minus")
                        .font(.glyph(.small, weight: .medium))
                        .accessibilityHidden(true)
                    DiffStat(added: additions, removed: deletions)
                })
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("composer.diffStat")
        .accessibilityLabel("Workspace changes: \(additions) added, \(deletions) removed")
        .accessibilityHint("Opens the Changes page")
    }
}
#endif

#if canImport(UIKit)
import SwiftUI

/// The background-work track (`app/src/background-work/index.tsx` `BackgroundWorkTrack`): the
/// running mark and the job count, opening the sheet that lists the jobs and stops them. It is on
/// screen only while work is running; every pushed update replaces the store's list.
struct BackgroundWorkTrackPill: View {
    let count: Int
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// "1 background task" / "2 background tasks", inflected by the system.
    private var label: Text {
        Text("^[\(count) background task](inflect: true)")
    }

    var body: some View {
        Button(action: action) {
            ComposerTrackChip(content:
                HStack(spacing: Space.sm) {
                    Image(systemName: "terminal")
                        .font(.glyph(.small, weight: .medium))
                        .accessibilityHidden(true)
                    label.lineLimit(1)
                })
        }
        .buttonStyle(PaseoCardButtonStyle(reduceMotion: reduceMotion))
        .transition(.opacity)
        .accessibilityIdentifier("composer.backgroundWork")
        .accessibilityLabel(label)
        .accessibilityHint("Shows background work")
    }
}
#endif

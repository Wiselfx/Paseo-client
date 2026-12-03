#if canImport(UIKit)
import SwiftUI

/// The capsule chrome every above-composer track pill shares (`app/src/composer/tracks.tsx`
/// `ComposerTrackPill`): one quiet chip, the same height as the subagent track's, so the strip
/// reads as one family whatever each pill contains.
struct ComposerTrackChip<Content: View>: View {
    let content: Content

    init(content: Content) {
        self.content = content
    }

    var body: some View {
        content
            .font(.paseo(.footnote))
            // Counts ("3/7 tasks") change in place; tabular digits keep every pill after this one
            // from shifting by a glyph width at each count change.
            .monospacedDigit()
            .foregroundStyle(Palette.secondaryInk)
            .lineLimit(1)
            .padding(.horizontal, Space.md)
            .frame(minHeight: ComposerTrackMetrics.pillHeight)
            .background(Palette.chip, in: .capsule)
            .padding(.vertical, Space.xs)
            .contentShape(.capsule)
    }
}
#endif

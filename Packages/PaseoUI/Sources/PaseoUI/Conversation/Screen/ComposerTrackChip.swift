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
            .foregroundStyle(Palette.secondaryInk)
            .lineLimit(1)
            .padding(.horizontal, 14)
            .frame(minHeight: 36)
            .background(Palette.chip, in: .capsule)
            // 36 + 8 = 44 pt hit area, as SubagentTrackPill does.
            .padding(.vertical, Space.xs)
            .contentShape(.capsule)
    }
}
#endif

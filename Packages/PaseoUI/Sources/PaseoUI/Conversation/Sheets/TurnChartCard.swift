#if canImport(UIKit)
import SwiftUI

/// One per-turn chart card: its caption, then a slot reserved at `Metrics.turnChartHeight` from
/// the first frame. The empty and populated states draw the same two cards, so the first
/// completed turn fades pixels into a box that is already on screen instead of growing the
/// section by about 170 pt in one frame.
struct TurnChartCard<Content: View>: View {
    let title: String
    let content: Content

    init(title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Text(title)
                .font(.paseo(.footnote, weight: .medium))
                .foregroundStyle(Palette.secondaryInk)
                .padding(.horizontal, Space.lg)
            content
                // `minHeight`: the slot grows at large text sizes instead of clipping.
                .frame(maxWidth: .infinity)
                .frame(minHeight: Metrics.turnChartHeight)
        }
    }
}
#endif

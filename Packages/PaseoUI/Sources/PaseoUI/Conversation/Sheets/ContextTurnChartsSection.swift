#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// Output tokens and cost per turn, last 30, live turns only: the series starts
/// where data starts, never with fake zeros for older turns. Both boxes are
/// reserved from the first frame whether or not any turn has been observed.
struct ContextTurnChartsSection: View {
    let points: [TurnUsagePoint]

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            ContextSectionLabel(title: "Usage per turn")
            if points.isEmpty {
                // Both cards are reserved now; the charts fade into these same slots.
                TurnChartCard(title: "Output per turn") {
                    placeholder("No turns yet")
                }
                TurnChartCard(title: "Cost per turn") {
                    placeholder("No turns yet")
                }
            } else {
                OutputPerTurnChart(points: points)
                    .transition(.opacity)
                CostPerTurnChart(points: points)
                    .transition(.opacity)
            }
        }
        .animation(Motion.fade.resolved(reduceMotion: reduceMotion), value: points.isEmpty)
    }

    private func placeholder(_ text: String) -> some View {
        Text(text)
            .font(.paseo(.callout))
            .foregroundStyle(Palette.tertiaryInk)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, Space.lg)
    }
}
#endif

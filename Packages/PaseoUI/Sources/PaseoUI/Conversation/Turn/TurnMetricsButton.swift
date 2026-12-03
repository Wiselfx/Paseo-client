#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// The turn footer's stats button (CH20). A provider that reported no metrics for this turn gets
/// no button at all. On iPhone the details open in a content-sized sheet, matching the other
/// footer actions' 28pt glyph in a 44pt tap target so the footer's height never changes when the
/// button appears (upstream `components/turn-metrics.tsx:32-60`).
struct TurnMetricsButton: View {
    let metrics: [AgentMetric]
    @State private var showsDetails = false

    var body: some View {
        Button {
            showsDetails = true
        } label: {
            Image(systemName: "chart.bar")
                .font(.glyph(.regular, weight: .light))
                .foregroundStyle(Palette.tertiaryInk)
                .frame(width: 28, height: 28)
                .frame(width: 44, height: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.paseoPress)
        .accessibilityLabel("Turn stats")
        .accessibilityHint("Shows this turn's provider stats")
        .sheet(isPresented: $showsDetails) {
            TurnMetricsSheet(metrics: metrics)
        }
    }
}
#endif

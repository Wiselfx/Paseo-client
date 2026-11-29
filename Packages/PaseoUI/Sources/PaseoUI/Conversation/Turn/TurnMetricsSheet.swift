#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// The turn's provider-reported stats, one label/value row per metric. The provider owns the
/// words and the tone; this only lines them up (upstream `components/metrics-list.tsx:9-27`).
struct TurnMetricsSheet: View {
    let metrics: [AgentMetric]

    var body: some View {
        SheetScaffold("Turn stats", detents: .mediumLarge) {
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(Array(metrics.enumerated()), id: \.offset) { index, metric in
                        TurnMetricRow(metric: metric)
                        if index < metrics.count - 1 { RowDivider() }
                    }
                }
                .background(Palette.panel, in: .rect(cornerRadius: Radius.group))
                .padding(Space.lg)
            }
            .scrollIndicators(.hidden)
        }
    }
}
#endif

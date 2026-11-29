#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// One provider stat in the turn stats sheet. The tone colours only the value; the label stays
/// muted so the provider's emphasis is what stands out (upstream `metrics-list.tsx:29-62`).
struct TurnMetricRow: View {
    let metric: AgentMetric

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(metric.label)
                .font(.paseo(.callout))
                .foregroundStyle(Palette.secondaryInk)
                .lineLimit(1)
            Spacer(minLength: Space.lg)
            Text(metric.value)
                .font(.paseo(.callout))
                .monospacedDigit()
                .foregroundStyle(valueInk)
                .lineLimit(1)
                .multilineTextAlignment(.trailing)
        }
        .padding(.horizontal, Space.lg)
        // `minHeight`, not `height`: at the largest Dynamic Type sizes the row grows with its
        // text instead of clipping the value.
        .frame(minHeight: 44)
        .accessibilityElement(children: .combine)
    }

    private var valueInk: Color {
        switch metric.tone {
        case .ok: Palette.successInk
        case .warning: Palette.warning
        case .danger: Palette.failureInk
        default: Palette.ink
        }
    }
}
#endif

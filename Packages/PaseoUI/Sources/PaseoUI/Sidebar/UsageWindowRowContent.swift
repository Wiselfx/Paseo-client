#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// One usage window's label, value, reset time and optional pin. The row turns vertical at
/// accessibility sizes so the countdown, which sighted users rely on to know when a limit
/// clears, never truncates.
struct UsageWindowRowContent: View {
    let display: UsageWindowDisplay
    let reset: String
    let pinned: Bool
    let showsPin: Bool

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            header
            ClaudeUsageBar(
                percent: display.percent ?? 0, width: SidebarMetrics.usageDetailMeterWidth)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .contentShape(.rect)
    }

    /// One line normally; stacked at accessibility sizes, where the countdown needs the width.
    private var header: some View {
        let layout =
            dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            Text(display.label)
                .font(.paseo(.footnote, weight: .medium))
                .foregroundStyle(Palette.ink)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
            if !dynamicTypeSize.isAccessibilitySize {
                Spacer(minLength: 8)
            }
            Text(display.value)
                .monospacedDigit()
                .font(.paseo(.footnote, weight: .medium))
                .foregroundStyle(display.percent == nil ? Palette.secondaryInk : Palette.ink)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
            Text(reset)
                .font(.paseo(.caption))
                .foregroundStyle(display.isAtRisk ? Palette.warning : Palette.secondaryInk)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 1)
                .fixedSize(horizontal: !dynamicTypeSize.isAccessibilitySize, vertical: true)
            if showsPin {
                Image(systemName: pinned ? "pin.fill" : "pin")
                    .font(.glyph(.small, weight: .medium))
                    .foregroundStyle(pinned ? Palette.ink : Palette.tertiaryInk)
                    .accessibilityHidden(true)
            }
        }
    }
}
#endif

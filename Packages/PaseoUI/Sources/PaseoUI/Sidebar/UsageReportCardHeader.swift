#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// The card's title row: source, account, plan, then the last successful fetch. Upstream
/// `timing.updated` / `lastUpdated` / `noSuccessfulUpdate` (en.ts:2282-2284, card.tsx:255-280):
/// the last successful fetch, never a failed one. A manual report that was never checked has no
/// freshness line at all (cfa4536358).
struct UsageReportCardHeader: View {
    let report: UsageReportEntry
    let content: UsageReportContent
    let now: Date
    let onRefresh: (() -> Void)?
    /// A targeted load for this report is in flight; the Refresh is disabled meanwhile.
    var isRefreshing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: Space.sm) {
                Text(report.sourceLabel)
                    .font(.paseo(.callout, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                if let account = report.accountLabel {
                    Text(account)
                        .font(.paseo(.caption))
                        .foregroundStyle(Palette.captionInk)
                        .lineLimit(1)
                }
                Spacer(minLength: Space.sm)
                if let plan = content.planLabel {
                    Text(plan)
                        .font(.paseo(.caption2, weight: .semibold))
                        .foregroundStyle(Palette.secondaryInk)
                        .padding(.horizontal, Space.sm)
                        .padding(.vertical, Space.xs)
                        .background(Palette.chip, in: .capsule)
                }
                if let onRefresh {
                    Button(action: onRefresh) {
                        Image(systemName: "arrow.clockwise")
                            .font(.glyph(.regular, weight: .medium))
                            .frame(width: Metrics.hitSize, height: Metrics.hitSize)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Palette.secondaryInk)
                    .disabled(isRefreshing)
                    .accessibilityLabel(
                        isRefreshing
                            ? "Refreshing \(report.sourceLabel) usage"
                            : "Refresh \(report.sourceLabel) usage")
                    .accessibilityIdentifier("usage.refresh.\(report.id)")
                }
            }
            if content.notice == nil {
                Text(
                    UsageFormat.freshness(
                        content.successfulAt, retained: content.retained, now: now)
                )
                .font(.paseo(.caption2))
                .foregroundStyle(Palette.captionInk)
            }
        }
    }
}
#endif

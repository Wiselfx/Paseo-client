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
                    Menu {
                        Button("Refresh", systemImage: "arrow.clockwise", action: onRefresh)
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .labelStyle(.iconOnly)
                    .accessibilityLabel("Usage options")
                    .accessibilityHint("Refresh this account's usage")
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

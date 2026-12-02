#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// One account's usage card, shared by the Usage sheet and Settings → Host → Usage.
///
/// Every figure and sentence comes from `UsageModel.resolve`: the current outcome owns the
/// messages, the last successful fetch owns the values and the freshness. Window rows pin to the
/// sidebar summary while it is on (Upstream: `packages/app/src/usage/card.tsx:32-200`).
struct UsageReportCard: View {
    let report: UsageReportEntry
    let displayAs: UsageDisplayAs
    /// The windows pinned to the sidebar for this report's source.
    let pinnedWindowIds: Set<String>
    /// Whether window rows pin. Only while the sidebar summary is on.
    let pinnable: Bool
    /// Called with the window id of the row the user tapped.
    let onTogglePin: (String) -> Void
    /// A manual source's Refresh, from the card's menu (upstream cfa4536358).
    var onRefresh: (() -> Void)? = nil

    var body: some View {
        // A minute clock, so a rate limit's "Retrying in 14m" counts down while the card is on
        // screen (upstream `useRelativeTimeTick`, 5adfd4961c). Reading the clock inside the
        // timeline means the header, rows and balances all use the same value.
        TimelineView(.periodic(from: .now, by: 60)) { context in
            UsageReportCardBody(
                report: report,
                displayAs: displayAs,
                pinnedWindowIds: pinnedWindowIds,
                pinnable: pinnable,
                onTogglePin: onTogglePin,
                onRefresh: onRefresh,
                now: context.date)
        }
        // Re-read the clock when the report itself changes: a retry time that appears between
        // ticks must show its true countdown now, not up to a minute stale (upstream re-reads the
        // time when ticking starts, 5adfd4961c).
        .id(report)
    }
}

/// The card's content for one reading of the clock. `internal` so the clock test can draw it at
/// two fixed dates; production only reaches it through `TimelineView`.
struct UsageReportCardBody: View {
    let report: UsageReportEntry
    let displayAs: UsageDisplayAs
    let pinnedWindowIds: Set<String>
    let pinnable: Bool
    let onTogglePin: (String) -> Void
    let onRefresh: (() -> Void)?
    let now: Date

    var body: some View {
        let content = UsageModel.resolve(report, now: now)
        let balances = content.balances.map {
            UsageModel.display($0, retained: content.retained, now: now)
        }
        VStack(alignment: .leading, spacing: 12) {
            UsageReportCardHeader(
                report: report, content: content, now: now, onRefresh: onRefresh)
            if let notice = content.notice {
                // A neutral instruction, not a failure: "Not checked yet. Antigravity usage
                // updates only when you refresh it." (upstream cfa4536358).
                Text(notice)
                    .font(.paseo(.footnote))
                    .foregroundStyle(Palette.secondaryInk)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("usage.notice")
            }
            if !content.messages.isEmpty {
                // Upstream's problem sentences, verbatim (copy.ts:8-19).
                Text(content.messages.joined(separator: "\n"))
                    .font(.paseo(.footnote))
                    .foregroundStyle(Palette.secondaryInk)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(content.windows) { window in
                UsageWindowRow(
                    window: window,
                    // A pin matches every account of the source, so it names the source, not one
                    // account (Upstream: `card.tsx:269` uses `entry.sourceLabel`).
                    pinLabel:
                        "Pin \(report.sourceLabel) \(UsageFormat.providerUsageLabel(id: window.id, label: window.label))",
                    displayAs: displayAs,
                    retained: content.retained,
                    pinned: pinnedWindowIds.contains(window.id),
                    pinnable: pinnable,
                    now: now,
                    onTogglePin: { onTogglePin(window.id) })
            }
            ForEach(balances) { balance in
                UsageInfoRow(label: balance.label, value: balance.amountText)
            }
            ForEach(content.details) { detail in
                UsageInfoRow(label: detail.label, value: detail.value)
            }
        }
        .padding(16)
        .background(Palette.panel, in: .rect(cornerRadius: Radius.lg))
    }
}

/// The card's title row: source, account, plan, then the last successful fetch. Upstream
/// `timing.updated` / `lastUpdated` / `noSuccessfulUpdate` (en.ts:2282-2284, card.tsx:255-280):
/// the last successful fetch, never a failed one. A manual report that was never checked has no
/// freshness line at all (cfa4536358).
private struct UsageReportCardHeader: View {
    let report: UsageReportEntry
    let content: UsageReportContent
    let now: Date
    let onRefresh: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Text(report.sourceLabel)
                    .font(.paseo(.callout, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                if let account = report.accountLabel {
                    Text(account)
                        .font(.paseo(.caption))
                        .foregroundStyle(Palette.captionInk)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                if let plan = content.planLabel {
                    Text(plan)
                        .font(.paseo(.caption2, weight: .semibold))
                        .foregroundStyle(Palette.secondaryInk)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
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

/// A balance or detail line: muted label, value on the trailing edge.
private struct UsageInfoRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack(spacing: 12) {
            Text(label)
                .font(.paseo(.footnote))
                .foregroundStyle(Palette.secondaryInk)
            Spacer(minLength: 8)
            Text(value)
                .monospacedDigit()
                .font(.paseo(.footnote, weight: .medium))
                .foregroundStyle(Palette.ink)
        }
    }
}
#endif

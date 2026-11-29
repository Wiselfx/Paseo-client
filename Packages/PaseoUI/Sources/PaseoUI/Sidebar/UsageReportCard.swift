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

    var body: some View {
        // One clock and one read per card: the header, the rows and their balances all come from
        // the same values, so nothing is recomputed a second later in the same body.
        let now = Date()
        let content = UsageModel.resolve(report, now: now)
        let balances = content.balances.map {
            UsageModel.display($0, retained: content.retained, now: now)
        }
        VStack(alignment: .leading, spacing: 12) {
            UsageReportCardHeader(report: report, content: content, now: now)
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
/// the last successful fetch, never a failed one.
private struct UsageReportCardHeader: View {
    let report: UsageReportEntry
    let content: UsageReportContent
    let now: Date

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
            }
            Text(UsageFormat.freshness(content.successfulAt, retained: content.retained, now: now))
                .font(.paseo(.caption2))
                .foregroundStyle(Palette.captionInk)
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

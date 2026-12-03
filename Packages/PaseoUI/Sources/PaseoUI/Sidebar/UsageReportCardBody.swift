#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// The card's content for one reading of the clock. `internal` so the clock test can draw it at
/// two fixed dates; production only reaches it through `TimelineView`.
struct UsageReportCardBody: View {
    let report: UsageReportEntry
    let displayAs: UsageDisplayAs
    let pinnedWindowIds: Set<String>
    let pinnable: Bool
    let onTogglePin: (String) -> Void
    let onRefresh: (() -> Void)?
    /// A targeted load for this report is in flight; the header disables its Refresh.
    var isRefreshing = false
    let now: Date

    var body: some View {
        let content = UsageModel.resolve(report, now: now)
        let balances = content.balances.map {
            UsageModel.display($0, retained: content.retained, now: now)
        }
        VStack(alignment: .leading, spacing: Space.md) {
            UsageReportCardHeader(
                report: report, content: content, now: now, onRefresh: onRefresh,
                isRefreshing: isRefreshing)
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
        .padding(Space.lg)
        .background(Palette.panel, in: .rect(cornerRadius: Radius.lg))
    }
}
#endif

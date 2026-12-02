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
#endif

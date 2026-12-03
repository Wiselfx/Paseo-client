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
    /// A manual source's Refresh, from the card's header (upstream cfa4536358).
    var onRefresh: (() -> Void)? = nil
    /// A targeted load for this report is in flight; the header disables its Refresh.
    var isRefreshing = false

    var body: some View {
        card(at: Date())
            // Re-read the clock when the retry time changes: one that appears between ticks must
            // show its true countdown now, not up to a minute stale (upstream re-reads the time
            // when ticking starts, 5adfd4961c). Keying on the whole report would also tear down an
            // open Refresh and hash every field on each body pass.
            .id(retryAt)
    }

    /// A minute clock, so a rate limit's "Retrying in 14m" counts down while the card is on screen
    /// (upstream `useRelativeTimeTick`, 5adfd4961c). A card without a retry time shows no
    /// clock-driven text, so it is drawn as a plain view and a list of cards does not wake every
    /// minute. Both branches read `now` once and hand the same value to the whole body.
    @ViewBuilder
    private func card(at now: Date) -> some View {
        if retryAt != nil {
            TimelineView(.periodic(from: .now, by: 60)) { context in
                content(at: context.date)
            }
        } else {
            content(at: now)
        }
    }

    private func content(at now: Date) -> some View {
        UsageReportCardBody(
            report: report,
            displayAs: displayAs,
            pinnedWindowIds: pinnedWindowIds,
            pinnable: pinnable,
            onTogglePin: onTogglePin,
            onRefresh: onRefresh,
            isRefreshing: isRefreshing,
            now: now)
    }

    /// The report's retry time, if it is a failure that asked for one. This is the only field the
    /// card's clock depends on.
    private var retryAt: String? {
        guard case .failure(_, let retryAt) = report.report else { return nil }
        return retryAt
    }
}
#endif

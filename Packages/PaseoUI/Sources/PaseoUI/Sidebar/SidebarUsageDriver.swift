#if canImport(UIKit)
import PaseoStore
import SwiftUI
import UIKit

/// Reads the drawer's `\.isSurfaceObscured` in its own body (W1): the sidebar used to read it itself, so
/// every drawer motion re-evaluated the whole directory body to learn one `Bool`. This child owns the two
/// things that depend on it: reloading the usage footer when the drawer shows the sidebar (H4 §2: a
/// commit, not a drag frame) and the five-minute poll that runs only while the summary is on screen and
/// the app is in front (Upstream: packages/app/src/usage/queries.ts:36-39, 182-197).
struct SidebarUsageDriver: View {
    let session: HostSession
    let showUsage: Bool
    let load: () async -> Void

    @Environment(\.isSurfaceObscured) private var isSurfaceObscured
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .task(
                id: "\(showUsage)|\(session.hostUsage.isSupported)|\(isSurfaceObscured)|\(scenePhase)"
            ) { await poll() }
            .onChange(of: isSurfaceObscured) { _, obscured in
                guard !obscured else { return }
                Task { await load() }
            }
    }

    private func poll() async {
        guard showUsage, session.hostUsage.isSupported, !isSurfaceObscured, scenePhase == .active
        else { return }
        while !Task.isCancelled {
            // Count from when the reports themselves last moved, not from mount, so hiding and
            // showing the footer keeps the five-minute schedule (upstream
            // `nextUsagePollDelayMs`, 82415b7c15). A failed report, or one waiting on a retry,
            // is asked for sooner.
            try? await Task.sleep(for: .seconds(nextPollDelay()))
            guard !Task.isCancelled else { return }
            // Upstream runs its `refetchInterval` function again after every data update. A
            // drawer-open load or a pushed report can move the schedule while this task sleeps;
            // ask again only when the recomputed wait has run out, otherwise sleep the new one.
            // Without this a load the driver did not make was followed by a redundant poll less
            // than five minutes later (82415b7c15).
            guard nextPollDelay() <= 1 else { continue }
            _ = await session.hostUsage.load(forceRefresh: false)
        }
    }

    private func nextPollDelay() -> TimeInterval {
        UsageModel.nextPollDelay(
            reports: session.hostUsage.reports,
            updatedAt: session.hostUsage.lastPollUpdatedAt,
            now: Date(),
            interval: HostUsageStore.automaticPollInterval,
            errorInterval: HostUsageStore.failedReportPollInterval)
    }
}
#endif

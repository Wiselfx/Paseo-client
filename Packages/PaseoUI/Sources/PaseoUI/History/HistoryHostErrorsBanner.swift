#if canImport(UIKit)
import SwiftUI

/// Hosts that failed while the list still renders other hosts' history. Without it the list
/// silently under-reports, and under a query "No sessions match" becomes a claim the app has no
/// basis for. Upstream: `sessions-host-errors` in `sessions-screen.tsx`, with one
/// `sessions.hostLoadFailed` line per host ("<host>: Could not load history").
struct HistoryHostErrorsBanner: View {
    let hosts: [HistoryHost]

    var body: some View {
        VStack(spacing: Space.sm) {
            ForEach(hosts) { host in
                InlineBanner(
                    .failure,
                    title: "\(host.label): Could not load history",
                    systemImage: "exclamationmark.triangle"
                )
                .accessibilityIdentifier("history.hostError.\(host.id)")
            }
        }
        .padding(.horizontal, Space.lg)
        .padding(.bottom, Space.sm)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("history.hostErrors")
    }
}
#endif

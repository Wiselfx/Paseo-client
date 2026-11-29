#if canImport(UIKit)
import SwiftUI

/// Hosts that failed while the list still renders other hosts' schedules. Without it the list
/// silently under-reports, and an empty filter becomes a claim the app has no basis for.
/// Upstream: `schedules-host-errors` in `schedules-screen.tsx`, one line per host
/// ("<host>: Could not load schedules").
struct ScheduleHostErrorsBanner: View {
    let hosts: [SchedulesHost]

    var body: some View {
        VStack(spacing: Space.sm) {
            ForEach(hosts) { host in
                InlineBanner(
                    .failure,
                    title: "\(host.label): Could not load schedules",
                    systemImage: "exclamationmark.triangle"
                )
                .accessibilityIdentifier("schedules.hostError.\(host.id)")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("schedules.hostErrors")
    }
}
#endif

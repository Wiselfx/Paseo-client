#if canImport(UIKit)
import SwiftUI

/// One saved connection route on the host detail page: its kind, endpoint, the Active badge
/// and its live latency, with Remove. Upstream `ClientHostRouteRow`
/// (packages/app/src/screens/settings/client-hosts-page.tsx:223-270).
struct HostRouteRow: View {
    let route: HostSwitchEntry.Route
    /// The host is connected right now; the Active badge shows only then (upstream gates it
    /// on `connectionStatus === "online"`).
    let isOnline: Bool
    /// "..." while the probe runs, "—" when nothing was measured, the formatted value otherwise.
    let latencyText: String
    let remove: () -> Void

    private var isActive: Bool { route.isActive && isOnline }

    var body: some View {
        HStack(spacing: Space.md) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: Space.sm) {
                    Text(route.title)
                        .font(.paseo(.body))
                        .foregroundStyle(Palette.ink)
                    if isActive {
                        StatePill("Active", tone: .success)
                    }
                }
                if !route.endpoint.isEmpty {
                    Text(route.endpoint)
                        .font(.paseo(.footnote))
                        .foregroundStyle(Palette.secondaryInk)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Text(latencyText)
                .font(.paseo(.footnote))
                .monospacedDigit()
                .foregroundStyle(Palette.secondaryInk)
                .accessibilityLabel("Latency \(latencyText)")

            Button(role: .destructive, action: remove) {
                Text("Remove")
                    .font(.paseo(.callout))
                    .foregroundStyle(Palette.failureInk)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Remove \(route.title) route")
        }
        .padding(.horizontal, Space.lg)
        .padding(.vertical, Space.md)
        .frame(minHeight: 44)
        .contentShape(.rect)
        .panelRow()
    }
}
#endif

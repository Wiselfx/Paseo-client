#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// The circular Refresh button beside the Tailscale switch. It appears while the host is
/// unavailable, is starting, or the status read failed, so the user can install or start
/// Tailscale and continue without leaving the screen (upstream #10903).
struct TailscaleRefreshButton: View {
    let session: HostSession

    private var store: TailscaleStore { session.tailscale }

    var body: some View {
        Button(action: refresh) {
            ZStack {
                if store.isRefreshing {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "arrow.clockwise")
                        .font(.glyph(.regular, weight: .medium))
                }
            }
            .frame(width: Metrics.hitSize, height: Metrics.hitSize)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .foregroundStyle(Palette.secondaryInk)
        .disabled(store.refreshDisabled)
        // en.ts:1973-1974 refresh / refreshing
        .accessibilityLabel(store.isRefreshing ? "Refreshing..." : "Refresh")
        .accessibilityIdentifier("settings.tailscale.refresh")
    }

    private func refresh() {
        Task { await store.refreshStatus() }
    }
}
#endif

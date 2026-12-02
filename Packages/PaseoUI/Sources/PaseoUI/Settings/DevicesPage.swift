#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// Settings → Host → Devices: the ways another device reaches this host.
///
/// Relay pairs through a QR code and keeps its own page; Tailscale is the row below it. Upstream
/// shows both in one `WaysToConnect` card (`packages/app/src/devices/ways-to-connect.tsx`) on the
/// host's Devices page and in the setup phone step.
struct DevicesPage: View {
    let session: HostSession

    @Environment(\.scenePhase) private var scenePhase

    /// The poll task restarts when the app becomes active or the host reconnects; both events
    /// must read at once rather than wait up to 2 s for the next tick.
    private struct PollKey: Equatable {
        let active: Bool
        let online: Bool
        let supported: Bool
    }

    var body: some View {
        PageList {
            Section {
                ConnectedClientsCard(session: session)
            } header: {
                Text("Connected clients")
            }
            Section {
                PageLink(
                    SettingsRoute.pairDevice,
                    title: "Relay",
                    subtitle: "No setup, end-to-end encrypted, scan a QR code",
                    systemImage: "qrcode"
                )
                .accessibilityIdentifier("settings.devices.relay")
                TailscaleRow(session: session)
                    .panelRow()
            } header: {
                Text("Ways to connect")
            }
        }
        .inlinePageTitle("Devices")
        .task(
            id: PollKey(
                active: scenePhase == .active,
                online: session.tailscale.isHostOnline,
                supported: session.tailscale.supportsTailscale)
        ) {
            // The connected-clients card owns its own load trigger (connection, foreground and
            // `.idle`), so a host without Tailscale support still reloads it on reconnect.
            // Same cadence as upstream (`refetchInterval: 2_000`), and the loop only runs while
            // this page is on screen, the app is active, and the host is connected; the
            // disconnected row has nothing to read and must not show a read failure.
            guard scenePhase == .active, session.tailscale.isHostOnline,
                session.tailscale.supportsTailscale
            else { return }
            await session.tailscale.pollStatus()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                if Task.isCancelled { return }
                await session.tailscale.pollStatus()
            }
        }
    }
}
#endif

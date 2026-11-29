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

    var body: some View {
        PageList {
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
        .task(id: scenePhase) {
            // Same cadence as upstream (`refetchInterval: 2_000`), and the loop only runs while
            // this page is on screen and the app is active; becoming active reads at once.
            guard scenePhase == .active else { return }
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

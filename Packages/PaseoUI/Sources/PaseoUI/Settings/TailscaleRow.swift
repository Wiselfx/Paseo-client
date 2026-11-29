#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// The Tailscale row of Settings → Host → Devices, and the nested address row when the host is
/// listening on the tailnet.
///
/// A row, not a page: its switch answers immediately, a pending change already shows where it is
/// going, and the address sits under the label the way upstream nests it
/// (`packages/app/src/devices/tailscale-row.tsx`). The branches match upstream in order: a host
/// known to lack `features.tailscale` keeps the update row even while offline; otherwise a host
/// that is not connected gets the neutral row with no switch; only a connected host gets the
/// control and its address.
struct TailscaleRow: View {
    let session: HostSession

    private var store: TailscaleStore { session.tailscale }

    var body: some View {
        VStack(spacing: 0) {
            if store.hasServerInfo && !store.supportsTailscale {
                TailscaleUpdateRow()
            } else if store.isHostOnline && store.hasServerInfo {
                TailscaleControlRow(session: session)
                if let address = store.address {
                    RowDivider()
                    TailscaleAddressRow(address: address)
                }
            } else {
                // Upstream requires both `connection === "online"` and `serverInfo` for the
                // control; without them the row carries no value and no action.
                TailscaleDisconnectedRow()
            }
        }
    }
}
#endif

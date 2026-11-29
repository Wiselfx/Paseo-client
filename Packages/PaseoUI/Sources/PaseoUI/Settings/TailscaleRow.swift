#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// The Tailscale row of Settings → Host → Devices, and the nested address row when the host is
/// listening on the tailnet.
///
/// A row, not a page: its switch answers immediately, a pending change already shows where it is
/// going, and the address sits under the label the way upstream nests it
/// (`packages/app/src/devices/tailscale-row.tsx`). A host without `features.tailscale` keeps the
/// row but cannot change it; it links to the update docs instead.
struct TailscaleRow: View {
    let session: HostSession

    private var store: TailscaleStore { session.tailscale }

    var body: some View {
        VStack(spacing: 0) {
            if store.supportsTailscale {
                TailscaleControlRow(session: session)
            } else {
                TailscaleUpdateRow()
            }
            if let address = store.address {
                RowDivider()
                TailscaleAddressRow(address: address)
            }
        }
    }
}
#endif

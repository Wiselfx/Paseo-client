#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// Settings → Host → Devices' "Connected clients" card (upstream 914143e8b0).
///
/// Lists the host's connected clients with the scopes each holds, this device first, and the
/// inbound daemon links with the sessions routed through them. The card has its own states for a
/// host without `features.connectedClients`, a session without `access.manage`, loading, empty
/// and failure; on 0.17.4 it shows the update hint and asks nothing.
struct ConnectedClientsCard: View {
    let session: HostSession

    private var store: ConnectedClientsStore { session.connectedClients }

    private var isOnline: Bool {
        if case .connected = session.connection { return true }
        return false
    }

    var body: some View {
        Group {
            // Owns the load triggers on one zero-height row. On this `Group` they would run once
            // per client row, and a row scrolling off screen would release the observation.
            ConnectedClientsLifecycle(store: store, isOnline: isOnline)
            if !isOnline {
                ConnectedClientsStateRow(
                    title: "Unable to load connected clients",
                    subtitle: "Not connected to this host.")
            } else {
                switch store.phase {
                case .unsupported:
                    ConnectedClientsStateRow(
                        title: "Update this host to view connected clients",
                        subtitle: "This host does not report connected clients yet")
                case .permissionRequired:
                    ConnectedClientsStateRow(
                        title: "Access management required",
                        subtitle: "Your session does not have permission to view connected clients")
                case .idle, .loading:
                    ConnectedClientsStateRow(title: "Loading connected clients...")
                case .failed(let message):
                    ConnectedClientsStateRow(
                        title: "Could not load connected clients", subtitle: message,
                        retry: { Task { await store.load() } })
                case .ready where store.sessions.isEmpty:
                    ConnectedClientsStateRow(title: "No connected clients")
                case .ready:
                    ConnectedClientList(store: store)
                }
            }
        }
        .accessibilityIdentifier("settings.devices.connectedClients")
    }
}
#endif

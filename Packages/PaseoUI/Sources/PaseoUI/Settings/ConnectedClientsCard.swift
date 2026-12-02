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

    @Environment(\.scenePhase) private var scenePhase
    /// Guards the idle-triggered reload from firing for a card that is already leaving.
    @State private var isVisible = false

    private var store: ConnectedClientsStore { session.connectedClients }

    private var isOnline: Bool {
        if case .connected = session.connection { return true }
        return false
    }

    /// The card owns its load trigger: the connection coming back or the app returning to the
    /// foreground restarts the task, and the store returning to `.idle` (a reconnect resets it)
    /// starts a load. The key deliberately omits `phase`: including it would cancel the task the
    /// instant its own load sets `.loading`.
    private struct LoadKey: Equatable {
        let active: Bool
        let online: Bool
        /// Learned from `server_info`; the first frame renders before it arrives.
        let supported: Bool
        let canView: Bool
    }

    private var loadKey: LoadKey {
        LoadKey(
            active: scenePhase == .active, online: isOnline,
            supported: store.isSupported, canView: store.canViewClients)
    }

    var body: some View {
        Group {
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
        .task(id: loadKey) {
            guard scenePhase == .active, isOnline else { return }
            await store.loadIfNeeded()
        }
        .onChange(of: store.phase) { _, phase in
            // `.idle` means a connection finished resetting the store: ask again.
            guard isVisible, phase == .idle, scenePhase == .active, isOnline else { return }
            Task { await store.loadIfNeeded() }
        }
        .onAppear { isVisible = true }
        .onDisappear {
            // Stop the daemon's pushed snapshots once there is no card to read them. Fall out of
            // the idle-triggered reload first, or releasing would start a new observation.
            isVisible = false
            Task { await store.stopObserving() }
        }
        .accessibilityIdentifier("settings.devices.connectedClients")
    }
}
#endif

#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// Owns the connected-clients card's load triggers on one stable element.
///
/// These modifiers used to sit on the card's `Group`. A `Group` in a `List` applies its modifiers
/// to each row it emits, so with N clients every row ran its own task, appear and disappear: a
/// row scrolling off screen called `stopObserving()` and dropped the live observation, and its
/// `.idle` watcher then loaded again. A zero-height row runs them once for the card.
struct ConnectedClientsLifecycle: View {
    let store: ConnectedClientsStore
    let isOnline: Bool

    @Environment(\.scenePhase) private var scenePhase
    /// Guards the idle-triggered reload from firing for a card that is already leaving.
    @State private var isVisible = false

    /// The connection coming back or the app returning to the foreground restarts the task, and
    /// the store returning to `.idle` (a reconnect resets it) starts a load. The key deliberately
    /// omits `phase`: including it would cancel the task the instant its own load sets `.loading`.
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
        Color.clear
            .frame(height: 0)
            .listRowInsets(EdgeInsets())
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
            .accessibilityHidden(true)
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
                // Stop the daemon's pushed snapshots once there is no card to read them. Fall out
                // of the idle-triggered reload first, or releasing would start a new observation.
                isVisible = false
                Task { await store.stopObserving() }
            }
    }
}
#endif

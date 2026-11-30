import PaseoStore
import SwiftUI

extension View {
    /// Identifies the connected shell by the host session it renders (SA47).
    ///
    /// Switching primary replaces the session under one `.connected` branch in `RootView`.
    /// Without this identity, `PaseoShellView` keeps its `@State` (selected agent, open
    /// conversation, draft, panel tab, `homeSettled`) from the previous host: the composer sends
    /// to the old daemon, and the new session never runs `shellDidAppear` / `AttentionDelivery`'s
    /// `onAppear` (presence, attention focus, `restoreStartupScreen`, intent delivery). Re-keying
    /// drops only view state; the costly state (socket, agents, conversation stores, persisted
    /// drafts) lives in `HostSession`/`DraftStore`, so a switch costs a re-layout, not a
    /// reconnect. It also gives the outgoing shell its `onDisappear`, which stops that host's
    /// presence, before the incoming one starts its own.
    ///
    /// `RootView` and the simulator harness both call this, so the harness proves the app's own
    /// keying rather than a private copy of it.
    public func hostSessionIdentity(_ session: HostSession) -> some View {
        id(ObjectIdentifier(session))
    }
}

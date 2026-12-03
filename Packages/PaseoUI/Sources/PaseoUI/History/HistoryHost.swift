#if canImport(UIKit)
import Foundation
import PaseoStore

/// One daemon's History source: the host picker's stable id and label, plus the session that
/// owns its history store, workspaces and provider catalog.
///
/// Agent ids are unique only within a daemon, so History rows are keyed by
/// `"<host id>:<agent id>"` — upstream keys `serverId:agentId` for the same reason
/// (`use-agent-history.test.ts` keeps two hosts' identical agent ids apart). A single-host
/// screen passes one entry and renders exactly as before: no filter, no host label on rows.
struct HistoryHost: Identifiable, Sendable {
    /// Stable for the screen's lifetime. With a fleet this is the saved-host id.
    let id: String
    /// Shown in the host filter and, when several hosts are listed, on every row.
    let label: String
    let session: HostSession
    /// This device's icon and colour for the host. A host saved before appearance existed, or one
    /// the app has no saved row for, resolves the default icon (b6220fd9c6).
    var appearance: HostAppearance
    /// The host's live connection state. Computed from the session so the dot follows a
    /// reconnect while the picker is on screen (a stored snapshot would freeze at build time).
    @MainActor var connectionStatus: HostConnectionStatus {
        HostConnectionStatus(session.connection)
    }
    /// The daemon's detected machine kind, read live from the handshake.
    @MainActor var detectedMachineKind: String? { session.serverInfo?.machineKind }

    init(
        id: String, label: String, session: HostSession,
        appearance: HostAppearance = HostAppearance()
    ) {
        self.id = id
        self.label = label
        self.session = session
        self.appearance = appearance
    }

    /// The one-host case. The label never appears on screen (the filter and row labels are
    /// hidden below two hosts), but it is ready if a fleet later passes a saved-host label.
    @MainActor
    init(session: HostSession) {
        self.init(
            id: session.serverInfo?.serverId ?? "current",
            label: session.serverInfo?.hostname ?? "This host",
            session: session)
    }
}
#endif

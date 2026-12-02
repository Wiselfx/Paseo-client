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
    var appearance: HostAppearance = HostAppearance()

    init(
        id: String, label: String, session: HostSession,
        appearance: HostAppearance = HostAppearance()
    ) {
        self.id = id
        self.label = label
        self.session = session
        self.appearance = appearance
    }

    /// The daemon's detected machine kind, when the handshake reported one.
    @MainActor var detectedMachineKind: String? { session.serverInfo?.machineKind }

    /// The host's live connection state, read from its session.
    @MainActor var connectionStatus: HostConnectionStatus { HostConnectionStatus(session.connection) }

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

#if canImport(UIKit)
import PaseoStore

/// One daemon's Schedules source: the host filter's stable id and label, plus the session that
/// owns its schedules store, agents and workspaces.
///
/// Schedule ids are unique only within a daemon, so the list keys rows by
/// `"<host id>:<schedule id>"` — upstream keys `serverId:scheduleId` for the same reason
/// (`schedules-table.tsx`). A single-host sheet passes one entry and renders as before: no
/// filter and no host label on rows.
struct SchedulesHost: Identifiable {
    /// Stable for the screen's lifetime. With a fleet this is the saved-host id.
    let id: String
    /// Shown in the host filter and, when several hosts are listed, on every row.
    let label: String
    let session: HostSession
    /// This device's icon and colour for the host; the default resolves when none is saved.
    var appearance: HostAppearance
    /// The host's live connection state, read from the session so the dot follows a reconnect.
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

    /// The one-host case. The label never appears on screen while a single host is listed, but
    /// it is ready if a fleet later passes a saved-host label.
    @MainActor
    init(session: HostSession) {
        self.init(
            id: session.serverInfo?.serverId ?? "current",
            label: session.serverInfo?.hostname ?? "This host",
            session: session)
    }
}
#endif

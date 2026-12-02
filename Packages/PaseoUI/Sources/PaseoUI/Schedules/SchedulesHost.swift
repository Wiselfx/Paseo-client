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
    /// The host's connection state when the picker was built, read from its session.
    var connectionStatus: HostConnectionStatus
    /// The daemon's detected machine kind, when the handshake reported one.
    var detectedMachineKind: String?

    init(
        id: String, label: String, session: HostSession,
        appearance: HostAppearance = HostAppearance(),
        connectionStatus: HostConnectionStatus = .offline,
        detectedMachineKind: String? = nil
    ) {
        self.id = id
        self.label = label
        self.session = session
        self.appearance = appearance
        self.connectionStatus = connectionStatus
        self.detectedMachineKind = detectedMachineKind
    }

    /// The one-host case. The label never appears on screen while a single host is listed, but
    /// it is ready if a fleet later passes a saved-host label.
    @MainActor
    init(session: HostSession) {
        self.init(
            id: session.serverInfo?.serverId ?? "current",
            label: session.serverInfo?.hostname ?? "This host",
            session: session,
            connectionStatus: HostConnectionStatus(session.connection),
            detectedMachineKind: session.serverInfo?.machineKind)
    }
}
#endif

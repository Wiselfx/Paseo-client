import Foundation
import Observation
import PaseoKit
import PaseoProtocol

/// One daemon the app is connected to: its saved-host id, its display label and, once the
/// handshake has completed, the daemon's own server id.
public struct FleetHost: Identifiable, Hashable, Sendable {
    public let id: UUID
    public var label: String
    public var serverID: String?
    /// This device's icon, colour and badge for the host (upstream keeps it on the profile).
    public var appearance: HostAppearance

    public init(
        id: UUID, label: String, serverID: String? = nil,
        appearance: HostAppearance = HostAppearance()
    ) {
        self.id = id
        self.label = label
        self.serverID = serverID
        self.appearance = appearance
    }
}

/// One row of the All-hosts agent list: an agent and the host that owns it.
///
/// `id` is the host-qualified identity, because agent ids are only unique within a daemon.
public struct AggregatedAgent: Identifiable, Hashable, Sendable {
    public let hostID: UUID
    public let hostLabel: String
    public let serverID: String?
    /// The agent's project name on its own host, when the daemon placed it.
    public let projectName: String?
    public let agent: AgentSnapshot

    public var id: String { "\(hostID.uuidString):\(agent.id)" }
    public var agentID: String { agent.id }

    public init(
        hostID: UUID, hostLabel: String, serverID: String?, projectName: String?,
        agent: AgentSnapshot
    ) {
        self.hostID = hostID
        self.hostLabel = hostLabel
        self.serverID = serverID
        self.projectName = projectName
        self.agent = agent
    }
}

/// One live `HostSession` per connected daemon, plus the host facts the All-hosts surfaces need.
///
/// The fleet owns no connections and creates no sessions: `AppModel` remains the only place that
/// constructs a `DaemonConnection`, and a session's stores stay owned by that session. The fleet
/// only answers "which hosts are connected", "which one is on screen" and "what are all their
/// active agents, in one stable order".
///
/// Upstream: `packages/app/src/runtime/host-runtime.ts` (one runtime per host, 1897), and
/// `packages/app/src/hooks/use-aggregated-agents.ts:35-169` (the All-hosts projection).
@MainActor @Observable
public final class HostFleet {
    /// Saved-host rows, in connect/attach order. Use `orderedHosts` for display.
    public private(set) var hosts: [FleetHost] = []
    /// The live session for each connected saved host.
    public private(set) var sessions: [UUID: HostSession] = [:]
    /// The host whose session the shell renders. Nil only before the first connect.
    public private(set) var primaryHostID: UUID?
    /// Last background connection failure, for status surfaces. Cleared on attach.
    public private(set) var connectionErrors: [UUID: String] = [:]

    public init() {}

    // MARK: Reading

    public var primary: HostSession? {
        primaryHostID.flatMap { sessions[$0] }
    }

    public var primaryHost: FleetHost? {
        primaryHostID.flatMap(host(for:))
    }

    /// Two or more live sessions. Every All-hosts surface is hidden below this, so the
    /// single-host app renders exactly as it always did.
    public var hasMultipleHosts: Bool { sessions.count > 1 }

    public func session(for hostID: UUID) -> HostSession? { sessions[hostID] }

    /// Whether any host already answers to this daemon id. One daemon is one session
    /// (upstream keys `serverId:agentId`); a second connection to it must not attach.
    public func hasHost(serverID: String) -> Bool {
        hosts.contains { host in
            (host.serverID ?? sessions[host.id]?.serverInfo?.serverId) == serverID
        }
    }

    public func host(for hostID: UUID) -> FleetHost? {
        hosts.first { $0.id == hostID }
    }

    public func label(for hostID: UUID) -> String {
        host(for: hostID)?.label ?? hostID.uuidString
    }

    public func connectionError(for hostID: UUID) -> String? {
        connectionErrors[hostID]
    }

    /// Saved hosts whose last background connect failed, in the same display order as the
    /// All-hosts list. These have no session, so they are status rows, never agent rows.
    public var failedHosts: [FleetHost] {
        orderedHosts.filter { connectionErrors[$0.id] != nil }
    }

    /// Primary first, then labels in localized order, with the id as a stable tie-break.
    public var orderedHosts: [FleetHost] {
        hosts.sorted { left, right in
            if left.id == primaryHostID { return right.id != primaryHostID }
            if right.id == primaryHostID { return false }
            let order = left.label.localizedStandardCompare(right.label)
            if order != .orderedSame { return order == .orderedAscending }
            return left.id.uuidString < right.id.uuidString
        }
    }

    /// Every connected host's active agents, running first and newest activity next.
    ///
    /// The row set is derived from the sessions on each read. Views observe the sessions through
    /// this property, so a delta on any host re-evaluates the list; nothing outside the sessions
    /// caches agent copies. Ties break on the host-qualified id so the order is deterministic.
    public var aggregatedAgents: [AggregatedAgent] {
        var rows: [AggregatedAgent] = []
        for host in orderedHosts {
            guard let session = sessions[host.id] else { continue }
            let serverID = host.serverID ?? session.serverInfo?.serverId
            for agent in session.agents where agent.archivedAt == nil && agent.background != true {
                rows.append(
                    AggregatedAgent(
                        hostID: host.id, hostLabel: host.label, serverID: serverID,
                        projectName: session.projects[agent.id]?.projectName, agent: agent))
            }
        }
        // Parse each timestamp once, not twice per comparison (upstream does the same:
        // use-aggregated-agents.ts:128 sorts on a precomputed date and a running flag).
        let dated = rows.map {
            (row: $0, date: PaseoDate.parse($0.agent.lastActivityAt ?? $0.agent.updatedAt))
        }
        let sorted = dated.sorted { left, right in
            let leftRunning = left.row.agent.status == .running
            let rightRunning = right.row.agent.status == .running
            if leftRunning != rightRunning { return leftRunning }
            switch (left.date, right.date) {
            case let (leftDate?, rightDate?) where leftDate != rightDate:
                return leftDate > rightDate
            case (_?, nil):
                return true
            case (nil, _?):
                return false
            default:
                return left.row.id < right.row.id
            }
        }
        return sorted.map { $0.row }
    }

    // MARK: Mutating

    /// Adds or replaces one host's session. Replacing keeps the host's primary status.
    ///
    /// One daemon is one session (upstream keys `serverId:agentId`). A saved-row merge can leave
    /// two host rows naming the same daemon; the session passed here is the one just connected,
    /// so it wins and any other host for that daemon is detached first.
    public func attach(
        _ session: HostSession, id: UUID, label: String, serverID: String?,
        asPrimary: Bool, appearance: HostAppearance = HostAppearance()
    ) {
        if let serverID {
            for other in hosts
            where other.id != id
                && (other.serverID == serverID
                    || sessions[other.id]?.serverInfo?.serverId == serverID)
            {
                detach(other.id)
            }
        }
        if let index = hosts.firstIndex(where: { $0.id == id }) {
            hosts[index].label = label
            if let serverID { hosts[index].serverID = serverID }
            hosts[index].appearance = appearance
        } else {
            hosts.append(
                FleetHost(id: id, label: label, serverID: serverID, appearance: appearance))
        }
        sessions[id] = session
        connectionErrors[id] = nil
        if asPrimary || primaryHostID == nil {
            primaryHostID = id
        }
    }

    public func updateHost(
        id: UUID, label: String? = nil, serverID: String? = nil,
        appearance: HostAppearance? = nil
    ) {
        guard let index = hosts.firstIndex(where: { $0.id == id }) else { return }
        if let label { hosts[index].label = label }
        if let serverID { hosts[index].serverID = serverID }
        if let appearance { hosts[index].appearance = appearance }
    }

    /// Removes a host. When it was primary, the next host in display order becomes primary.
    public func detach(_ id: UUID) {
        sessions[id] = nil
        hosts.removeAll { $0.id == id }
        connectionErrors[id] = nil
        guard primaryHostID == id else { return }
        // A failed host has a row but no session; it must never become primary.
        primaryHostID = orderedHosts.first { sessions[$0.id] != nil }?.id
    }

    public func removeAll() {
        hosts.removeAll()
        sessions.removeAll()
        connectionErrors.removeAll()
        primaryHostID = nil
    }

    public func setPrimary(_ id: UUID) {
        guard sessions[id] != nil else { return }
        primaryHostID = id
    }

    /// Records a failed background connect. A failure happens before `attach`, so the label is
    /// what gives the host a row to show; reporting a non-nil message adds that row if needed.
    ///
    /// An error with no label for an id that has no row is ignored: nothing could surface it (the
    /// All-hosts status rows come from `hosts`), and recording it would make the section appear
    /// empty. Passing a label, or a nil message (clearing), is always safe.
    public func reportConnectionError(_ message: String?, for id: UUID, label: String? = nil) {
        if message != nil {
            if let index = hosts.firstIndex(where: { $0.id == id }) {
                if let label { hosts[index].label = label }
            } else if let label {
                hosts.append(FleetHost(id: id, label: label))
            } else {
                return
            }
        }
        connectionErrors[id] = message
    }

    /// Nudges every session, not only the one on screen. Each session decides whether it is
    /// reconnecting or refused; a connected one is left alone.
    public func reconnectAll() {
        for host in orderedHosts {
            sessions[host.id]?.reconnectNow()
        }
    }
}

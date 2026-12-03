import Foundation
import Observation
import PaseoKit
import PaseoProtocol

/// Orchestration skills for one host: the bundled skill folders the daemon installs into the
/// agent homes, the selection stored in the daemon config, and the install/update/uninstall and
/// selection RPCs that drive them.
///
/// The daemon is the only writer. Every call returns a fresh status, which this store adopts, so
/// the row reflects what the host actually has rather than an assumed optimistic state.
/// Gated on `features.skillManagement` (messages.ts:4173); an old host never answers these
/// requests, so this store never sends them.
///
/// Upstream: `packages/app/src/agent-skills/use-agent-skills.ts`.
@MainActor @Observable
public final class AgentSkillsStore {
    public enum Phase: Sendable, Equatable {
        case idle
        case loading
        case ready
        case failed(String)
    }

    public private(set) var phase: Phase = .idle
    /// The host's last reported status. Nil until `load()` succeeds.
    public private(set) var status: AgentSkillsStatus?
    /// True while a status, reconcile, uninstall or save request is in flight.
    public private(set) var isWorking = false
    /// Last failed load or action. Successful calls clear it.
    public private(set) var error: String?

    /// `features.skillManagement` (daemon v0.4.0). Without it the section shows an update hint.
    public private(set) var supportsSkillManagement = false

    private let client: any DaemonClient
    /// The host connection, when this store belongs to a `HostSession`.
    private let connection: ConnectionGate?
    /// Set when someone asked for the status. A page opened while the host was still connecting
    /// asks once; the connection hook then performs the load when the capability is known.
    @ObservationIgnored private var loadRequested = false
    /// The connection generation of the last completed status request.
    @ObservationIgnored private var lastAttemptGeneration: Int?
    /// Bumped for every status request. A load that a reconnect superseded drops its answer
    /// instead of overwriting the fresh status.
    @ObservationIgnored private var loadToken = 0
    /// The connection generation the in-flight status request belongs to. Nil when none runs.
    @ObservationIgnored private var inFlightGeneration: Int?

    public init(client: any DaemonClient, connection: ConnectionGate? = nil) {
        self.client = client
        self.connection = connection
    }

    // MARK: Derived state

    /// Whether the host has Paseo's skills installed in any form, current or not. Upstream
    /// `areSkillsInstalled`: the row's switch value.
    public var isInstalled: Bool {
        guard let status else { return false }
        return status.state != .notInstalled
    }

    /// Installs and updates owed, excluding deletions. Deleting a deselected skill is a choice
    /// made in the picker, not an update to offer here (upstream `maintenanceOps`).
    public var maintenanceOps: [AgentSkillOperation] {
        status?.ops.filter { $0.kind != .delete } ?? []
    }

    /// The bundled skills the picker lists.
    public var available: [String] { status?.available ?? [] }

    /// The saved selection, when known.
    public var selection: AgentSkillSelection? { status?.selection }

    /// The installed skills lag behind the bundle: the row offers Update.
    public var needsUpdate: Bool {
        status?.state == .drift && !maintenanceOps.isEmpty
    }

    /// Whether the saved selection names any skill there is to install. Nothing picked means
    /// nothing to turn on; the picker is the way forward (upstream `hasSelectedSkills`).
    public var hasSelectedSkills: Bool {
        guard let status else { return false }
        switch status.selection {
        case .all: return !status.available.isEmpty
        case .custom(let names): return names.contains { status.available.contains($0) }
        }
    }

    /// One line describing the pending update, for the confirmation sheet:
    /// "Add skill paseo", "Update skill paseo-help", sorted add before update then by name.
    public var updateMessage: String {
        maintenanceOps
            .sorted { lhs, rhs in
                if rank(lhs.kind) != rank(rhs.kind) { return rank(lhs.kind) < rank(rhs.kind) }
                return lhs.name < rhs.name
            }
            .map { "\(actionLabel($0.kind)) \($0.name)" }
            .joined(separator: "\n")
    }

    private func rank(_ kind: AgentSkillOperation.Kind) -> Int {
        switch kind {
        case .add: 0
        case .update: 1
        case .delete: 2
        case .unknown: 3
        }
    }

    private func actionLabel(_ kind: AgentSkillOperation.Kind) -> String {
        switch kind {
        case .add: "Add skill"
        case .update: "Update skill"
        case .delete: "Delete skill"
        case .unknown: "Change skill"
        }
    }

    // MARK: HostSession handoff

    /// Called once per `server_info`; the capability flag is read here and nowhere else. A later
    /// call means the daemon reconnected, and the connection hook reloads a status that had been
    /// read (or asked for) before.
    internal func serverInfoChanged(_ info: ServerInfo?) {
        supportsSkillManagement = info?.hasFeature("skillManagement") ?? false
    }

    /// Reloads after a reconnect, once per connection. A page that is already open does not get
    /// another `.task`, so the session tells this store the host returned. A load still waiting
    /// from the old connection is superseded, not skipped: `load` starts the new one.
    internal func reloadAfterReconnect() async {
        guard supportsSkillManagement, !isWorking else { return }
        guard loadRequested || phase == .ready || phase == .loading || isFailed else { return }
        // Nothing can be reloaded until the host is back, and waiting here would block the caller
        // that is about to bring it back. The resync hook runs on `.connected`.
        guard connection?.isConnected ?? true else { return }
        if let connection, connection.isConnected,
            lastAttemptGeneration == connection.connectedGeneration
        {
            return
        }
        await load()
    }

    private var isFailed: Bool {
        if case .failed = phase { return true }
        return false
    }

    // MARK: Actions

    /// Reads the status. Safe to call again (pull to refresh, or after a reconnect). A call made
    /// while the host is connecting waits for it instead of failing with `Disconnected.`.
    public func load() async {
        loadRequested = true
        // A read that overlapped a mutation could store a pre-mutation status, so a mutation
        // wins and the next appearance refreshes.
        guard supportsSkillManagement, !isWorking else { return }
        let generation = connection?.connectedGeneration
        // A request already running on this connection is the answer. A reconnect changes the
        // generation, and the new call below supersedes the old request instead of sharing it.
        if phase == .loading, inFlightGeneration == generation { return }

        loadToken &+= 1
        let token = loadToken
        inFlightGeneration = generation
        phase = .loading
        var didStartRequest = false
        do {
            if let connection, !connection.isConnected {
                try await connection.waitUntilConnected()
            }
            guard token == loadToken else { return }
            let attemptGeneration = connection?.connectedGeneration
            lastAttemptGeneration = attemptGeneration
            inFlightGeneration = attemptGeneration
            didStartRequest = true
            let response = try await client.send(AgentSkillsGetStatusRequest())
            guard token == loadToken else { return }
            apply(response.status)
            phase = .ready
            error = nil
        } catch is CancellationError {
            guard token == loadToken else { return }
            if phase == .loading { phase = .idle }
        } catch {
            guard token == loadToken else { return }
            let message = skillsErrorText(error)
            phase = .failed(message)
            self.error = message
            if !didStartRequest {
                lastAttemptGeneration = connection?.connectedGeneration
            }
        }
        if token == loadToken { inFlightGeneration = nil }
    }

    /// Installs missing skills and updates changed ones. Returns whether the host ends with the
    /// skills installed. Failures set `error`.
    @discardableResult
    public func reconcile() async -> Bool {
        guard supportsSkillManagement, !isWorking else { return false }
        isWorking = true
        defer { isWorking = false }
        do {
            let response = try await client.send(AgentSkillsReconcileRequest())
            apply(response.status)
            error = nil
            return response.status.state != .notInstalled
        } catch {
            self.error = skillsErrorText(error)
            return false
        }
    }

    /// Removes every Paseo-managed skill directory. Returns whether the host ends uninstalled.
    /// The caller confirms first: this deletes whole folders, including user files inside them.
    @discardableResult
    public func uninstall() async -> Bool {
        guard supportsSkillManagement, !isWorking else { return false }
        isWorking = true
        defer { isWorking = false }
        do {
            let response = try await client.send(AgentSkillsUninstallRequest())
            apply(response.status)
            error = nil
            return response.status.state == .notInstalled
        } catch {
            self.error = skillsErrorText(error)
            return false
        }
    }

    /// Saves the selection and converges the directories. The result may instead ask for
    /// confirmation of deletions; the caller retries with `result.confirmationRequired.removals`
    /// as `confirmedRemovals`. Throws on a transport or daemon failure, with `error` set too.
    public func saveSelection(
        _ selection: AgentSkillSelection, confirmedRemovals: [String] = []
    ) async throws -> AgentSkillsSaveResult {
        guard supportsSkillManagement else {
            throw AgentSkillsStoreError.unsupported
        }
        isWorking = true
        defer { isWorking = false }
        do {
            let response = try await client.send(
                AgentSkillsSaveSelectionRequest(
                    selection: selection,
                    confirmedRemovals: confirmedRemovals.isEmpty ? nil : confirmedRemovals))
            apply(response.status)
            error = nil
            return response
        } catch {
            self.error = skillsErrorText(error)
            throw error
        }
    }

    private func apply(_ status: AgentSkillsStatus) {
        self.status = status
        if phase != .ready { phase = .ready }
    }
}

public enum AgentSkillsStoreError: LocalizedError {
    case unsupported

    public var errorDescription: String? {
        "Update this host to manage orchestration skills."
    }
}

private func skillsErrorText(_ error: Error) -> String {
    if let error = error as? LocalizedError, let description = error.errorDescription {
        return description
    }
    return String(describing: error)
}

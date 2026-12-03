import Foundation
import Observation
import PaseoKit
import PaseoProtocol

// Connected clients and inbound daemon links for Settings → Host → Devices.
// Source: `daemon.clients.list.request` (observed with `subscriptionId`) and
// `daemon.clients.changed` (upstream 914143e8b0). Gated on `features.connectedClients`
// (daemon v0.19.0) and on the session holding `access.manage`; without either nothing is sent.

@MainActor @Observable
public final class ConnectedClientsStore {
    public enum Phase: Sendable, Equatable {
        case idle
        /// The host predates `features.connectedClients`.
        case unsupported
        /// The session cannot manage access, so the daemon would refuse the list.
        case permissionRequired
        case loading
        case ready
        case failed(String)
    }

    public private(set) var phase: Phase = .idle
    public private(set) var sessions: [DaemonSessionSummary] = []
    /// `features.connectedClients` on this connection.
    public private(set) var isSupported = false
    /// The session holds `access.manage`, or the daemon did not name permissions at all.
    public private(set) var canViewClients = true

    private let client: any DaemonClient
    private var subscriptionId: String?
    /// False before the first load, after a release, and after a disconnect. Pushed frames are
    /// ignored then, so a frame racing a release cannot re-open an observation nobody reads.
    private var isObserving = false

    public init(client: any DaemonClient) {
        self.client = client
    }

    /// The sessions with this device first, then the daemon's order. A stable partition keeps
    /// the daemon's order; a `sorted` comparator that answers false for ties does not guarantee
    /// it.
    public var orderedSessions: [DaemonSessionSummary] {
        sessions.filter { $0.isCurrentSession } + sessions.filter { !$0.isCurrentSession }
    }

    /// Reads the host's capabilities on every `server_info`.
    internal func update(serverInfo info: ServerInfo?) {
        guard let info else { return }
        isSupported = info.hasFeature("connectedClients")
        canViewClients =
            info.permissions?.contains(DaemonPermission.accessManage.wireValue) ?? true
        if !isSupported {
            subscriptionId = nil
            sessions = []
            phase = .unsupported
        } else if !canViewClients {
            subscriptionId = nil
            sessions = []
            phase = .permissionRequired
        } else if phase != .loading {
            // A fresh server_info (first connect or a reconnect) means the page may load again.
            phase = .idle
        }
    }

    /// Loads once per connection when the card appears; a reconnect resets the phase so the next
    /// appearance asks again.
    public func loadIfNeeded() async {
        guard isSupported, canViewClients else { return }
        guard case .idle = phase else { return }
        await load()
    }

    /// Lists the connected clients and, when the host supports it, keeps observing changes.
    /// A host without the feature is never asked anything.
    public func load() async {
        guard isSupported else {
            phase = .unsupported
            return
        }
        guard canViewClients else {
            phase = .permissionRequired
            return
        }
        phase = .loading
        isObserving = true
        do {
            let response = try await client.send(
                DaemonClientsListRequest(observe: true))
            guard !Task.isCancelled else {
                // The card left while the daemon was answering. Release the observation it
                // could not have known about, so pushes stop with the page.
                await client.releaseOwnedSubscription(response.subscriptionId)
                isObserving = false
                phase = .idle
                return
            }
            subscriptionId = response.subscriptionId
            apply(response.sessions)
            phase = .ready
        } catch {
            if error is CancellationError || Task.isCancelled {
                // The card went away or its connection key changed mid-load; the next trigger
                // must be able to ask again instead of showing an error the user never caused.
                isObserving = false
                phase = .idle
            } else if Self.isAccessDenied(error) {
                isObserving = false
                phase = .permissionRequired
            } else {
                // A failed refresh over a live observation keeps receiving pushes.
                if subscriptionId == nil { isObserving = false }
                phase = .failed(hostConnectedClientsErrorText(error))
            }
        }
    }

    /// One pushed `daemon.clients.changed`; only the observe subscription's frames count.
    internal func handle(messageType: String, raw: Data) {
        guard messageType == "daemon.clients.changed", isObserving, isSupported,
            canViewClients
        else { return }
        guard
            let changed = try? JSONDecoder().decode(
                SessionPayloadEnvelope<DaemonClientsChanged>.self, from: raw
            ).payload
        else { return }
        if let expected = subscriptionId, changed.subscriptionId != expected { return }
        if subscriptionId == nil { subscriptionId = changed.subscriptionId }
        apply(changed.sessions)
        phase = .ready
    }

    /// Releases the observe subscription when the card leaves the screen. Without this the daemon
    /// keeps pushing snapshots until the socket closes. The next load asks again.
    public func stopObserving() async {
        isObserving = false
        let released = subscriptionId
        subscriptionId = nil
        await client.releaseOwnedSubscription(released)
        // A load that started while the release was in flight now owns the observation.
        if !isObserving, isSupported, canViewClients, phase != .loading { phase = .idle }
    }

    /// A reconnect drops every subscription; the next load asks again.
    internal func disconnected() {
        isObserving = false
        subscriptionId = nil
        if isSupported, canViewClients, phase != .loading {
            phase = .idle
        }
    }

    private func apply(_ next: [DaemonSessionSummary]) {
        if sessions != next { sessions = next }
    }

    /// The daemon refuses a request without `access.manage` with `rpc_error` carrying
    /// `code: "access_denied"` and the sentence "Session is not authorized for
    /// daemon.clients.list.request" (`session.ts`). Only those known shapes count: a transport
    /// failure that merely mentions access (e.g. "Cannot access socket") is an ordinary error.
    private static func isAccessDenied(_ error: Error) -> Bool {
        guard let connectionError = error as? ConnectionError,
            case .protocolViolation(let message) = connectionError
        else { return false }
        let text = message.lowercased()
        return text.contains("access_denied")
            || text.contains("permission_denied")
            || text.contains("not authorized for daemon.clients.list.request")
    }
}

private func hostConnectedClientsErrorText(_ error: Error) -> String {
    switch error {
    case ConnectionError.disconnected: "Lost the connection to the daemon."
    case ConnectionError.timeout: "The daemon did not answer in time."
    case ConnectionError.protocolViolation(let message):
        "Unexpected reply from the daemon: \(message)"
    default: String(describing: error)
    }
}

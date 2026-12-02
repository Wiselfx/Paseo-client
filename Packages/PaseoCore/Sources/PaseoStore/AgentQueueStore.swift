import Foundation
import Observation
import PaseoKit
import PaseoProtocol

/// The host's durable message queues, one per agent, kept live over `agent.queue.sync.*`.
///
/// The host owns the queue when `features.agentMessageQueue` is advertised: it survives an app
/// restart, includes messages queued by other clients and agents, and is the only writer. This
/// store hydrates a snapshot, folds `agent.queue.update` deltas by sequence, catches up after a
/// gap or an epoch change, and sends withdraw/promote commands. It never edits the queue locally.
///
/// On a daemon without the feature (`0.17.4`) it sends no request at all; the client-only
/// `MessageQueue` keeps its existing behaviour there.
///
/// Upstream 6fffbb8c18: `packages/client/src/sync/registry.ts` (cursor/epoch handling) and
/// `packages/app/src/agent-queue/model.ts` (the busy guard and confirmed-withdraw hiding).
@MainActor @Observable
public final class AgentQueueStore {
    /// What the composer draws for one agent. The first item is sent next.
    public struct QueueState: Sendable, Equatable {
        public var items: [QueuedAgentMessage] = []
        /// The host waits for Send now or the next prompt before sending these.
        public var held = false
        /// Rows with a withdraw/promote command in flight; they take no second command.
        public var busy: Set<String> = []
        public var status: Status = .idle
        /// The daemon's partition generation. A change means our cursor is meaningless.
        public var epoch: String?
        /// The last collection sequence folded into `items`.
        public var headSeq = 0
        public var subscriptionId: String?
        /// The collection sequence of the last change applied to each id, removals included.
        /// This is a different counter from `QueuedAgentMessage.seq` (admission order, assigned
        /// once at enqueue): the collection sequence advances on every change to any row.
        var versions: [String: Int] = [:]

        public init() {}

        public var isEmpty: Bool { items.isEmpty }

        public func isBusy(_ messageId: String) -> Bool {
            busy.contains(messageId) || items.first { $0.id == messageId }?.state == .dispatching
        }
    }

    public enum Status: Sendable, Equatable {
        case idle
        case loading
        case ready
        case failed(String)
    }

    /// The result of one withdraw. `nil` is returned by `withdraw` when the row takes no command
    /// (already dispatching, or another command is in flight).
    public enum WithdrawOutcome: Sendable, Equatable {
        case withdrawn(QueuedAgentMessage?)
        /// `not_found` (another client removed it) or `already_dispatching`.
        case notWithdrawn(reason: String?)
        case failed(String)
    }

    public enum PromoteOutcome: Sendable, Equatable {
        case promoted
        case notPromoted(reason: String?)
        case failed(String)
    }

    /// True when this connection advertises `features.agentMessageQueue`. Re-evaluated on every
    /// `server_info`; a host without it is never asked and never receives these frames.
    public private(set) var isSupported = false

    private var queues: [String: QueueState] = [:]
    /// Agent ids whose conversation is open; re-subscribed on every reconnect.
    private var activeAgents: Set<String> = []
    /// The host's subscription id, by agent. Updates name no agent, only this id.
    private var subscriptions: [String: String] = [:]
    private let client: any DaemonClient
    private static let decoder = JSONDecoder()

    public init(client: any DaemonClient) {
        self.client = client
    }

    // MARK: Reads

    /// The host queue for one agent. An empty idle value when nothing is queued.
    public func queue(for agentId: String) -> QueueState {
        queues[agentId] ?? QueueState()
    }

    // MARK: Connection

    /// Called once per `server_info`. Turning the feature off drops the cursor so a later
    /// supporting connection starts from a snapshot instead of a stale epoch.
    public func serverInfoChanged(_ info: ServerInfo?) {
        let supported = info?.hasFeature("agentMessageQueue") == true
        guard supported != isSupported else { return }
        isSupported = supported
        guard !supported else { return }
        queues.removeAll()
        subscriptions.removeAll()
    }

    /// Opens one agent's queue: a snapshot plus a live subscription (or a cursor catch-up when
    /// this agent was open before). No request on an unsupported host.
    public func activate(agentId: String) async {
        activeAgents.insert(agentId)
        guard isSupported else { return }
        await load(agentId)
    }

    /// The conversation closed. Its cached rows stay for a quick reopen, but the host subscription
    /// is forgotten, so reopening catches up from the cursor.
    public func deactivate(agentId: String) {
        activeAgents.remove(agentId)
        if let subscriptionId = queues[agentId]?.subscriptionId {
            subscriptions.removeValue(forKey: subscriptionId)
        }
        if var state = queues[agentId] {
            state.subscriptionId = nil
            queues[agentId] = state
        }
    }

    /// A reconnect means the daemon forgot every subscription. Re-subscribe each open agent from
    /// its cursor; the daemon answers with changes, or a snapshot when the epoch moved.
    public func resubscribe() async {
        guard isSupported else { return }
        for agentId in activeAgents {
            await load(agentId)
        }
    }

    // MARK: Sync

    private func load(_ agentId: String) async {
        guard isSupported else { return }
        if queues[agentId]?.status == .loading { return }
        var state = queues[agentId] ?? QueueState()
        state.status = .loading
        queues[agentId] = state

        let cursor = state.epoch.map {
            AgentQueueCursor(epoch: $0, afterSeq: state.headSeq)
        }
        do {
            let response = try await client.send(
                AgentQueueSyncRequest(agentId: agentId, subscribe: true, sync: cursor))
            apply(response, to: agentId)
        } catch {
            var failed = queues[agentId] ?? QueueState()
            failed.status = .failed(paseoStoreErrorText(error))
            queues[agentId] = failed
        }
    }

    private func apply(_ response: AgentQueueSyncRequest.Response, to agentId: String) {
        var state = queues[agentId] ?? QueueState()

        if let previous = state.subscriptionId, let next = response.subscriptionId,
            previous != next
        {
            subscriptions.removeValue(forKey: previous)
        }
        if let subscriptionId = response.subscriptionId {
            state.subscriptionId = subscriptionId
            subscriptions[subscriptionId] = agentId
        }
        if let sync = response.sync {
            state.epoch = sync.epoch
        }

        if let snapshot = response.snapshot {
            state.items = snapshot.items.map(\.value).sorted { $0.seq < $1.seq }
            state.versions = Dictionary(
                snapshot.items.map { ($0.value.id, $0.seq) }, uniquingKeysWith: { max($0, $1) })
            state.held = snapshot.meta?.held ?? false
            state.headSeq =
                response.sync?.headSeq ?? snapshot.items.map(\.seq).max() ?? 0
            state.status = .ready
        } else if let delta = response.delta,
            response.sync?.mode == "changes" || response.sync == nil
        {
            Self.fold(delta, into: &state)
            if let headSeq = response.sync?.headSeq { state.headSeq = headSeq }
            state.status = .ready
        } else if response.error == nil {
            // A cursor the host already reached: `mode: unchanged` has no snapshot or delta.
            if let headSeq = response.sync?.headSeq { state.headSeq = headSeq }
            state.status = .ready
        }

        if let error = response.error, !error.isEmpty {
            state.status = .failed(error)
        }
        queues[agentId] = state
    }

    /// Folds one delta, judging every change by the wrapper's collection sequence against the
    /// last version applied for that id (removals leave a tombstone). `QueuedAgentMessage.seq` is
    /// admission order, assigned once at enqueue and never changed, so it is used only to sort
    /// rows. Upstream: `packages/client/src/sync/collection-reducer.ts` (`applyChanges`).
    private static func fold(_ delta: AgentQueueDelta, into state: inout QueueState) {
        for removal in delta.removals {
            guard removal.seq > (state.versions[removal.id] ?? 0) else { continue }
            state.versions[removal.id] = removal.seq
            state.items.removeAll { $0.id == removal.id }
        }
        for upsert in delta.upserts.sorted(by: { $0.seq < $1.seq }) {
            let value = upsert.value
            guard upsert.seq > (state.versions[value.id] ?? 0) else { continue }
            state.versions[value.id] = upsert.seq
            if let index = state.items.firstIndex(where: { $0.id == value.id }) {
                state.items[index] = value
            } else {
                state.items.append(value)
            }
        }
        state.items.sort { $0.seq < $1.seq }
        if let meta = delta.meta { state.held = meta.held }
    }

    /// Routes one unsolicited frame. Returns true when it was an `agent.queue.update`.
    @discardableResult
    public func handle(messageType: String, raw: Data) -> Bool {
        guard messageType == "agent.queue.update", isSupported else { return false }
        guard
            let update = try? Self.decoder.decode(
                SessionPayloadEnvelope<AgentQueueUpdate>.self, from: raw
            ).payload
        else { return true }
        guard let subscriptionId = update.subscriptionId,
            let agentId = subscriptions[subscriptionId]
        else { return true }

        var state = queues[agentId] ?? QueueState()
        if let epoch = state.epoch, epoch != update.epoch {
            // The host started a new generation; the cursor cannot bridge it.
            Task { await self.load(agentId) }
            return true
        }
        state.epoch = update.epoch
        // An older change, or one we already folded, changes nothing.
        guard update.seq > state.headSeq else { return true }
        // A gap: this subscription missed an update. Catch up instead of applying a delta on a
        // hole.
        guard update.prevSeq == state.headSeq else {
            Task { await self.load(agentId) }
            return true
        }
        Self.fold(update.event, into: &state)
        state.headSeq = update.seq
        queues[agentId] = state
        return true
    }

    // MARK: Commands

    /// Withdraws one row. Returns nil when the row is dispatching or another command is in flight
    /// — it takes no second command. A confirmed withdrawal leaves the list at once.
    public func withdraw(agentId: String, messageId: String) async -> WithdrawOutcome? {
        guard isSupported else { return nil }
        guard var state = queues[agentId], let row = state.items.first(where: { $0.id == messageId })
        else {
            return .notWithdrawn(reason: "not_found")
        }
        guard !state.isBusy(messageId) else { return nil }
        state.busy.insert(messageId)
        queues[agentId] = state
        defer {
            if var latest = queues[agentId] {
                latest.busy.remove(messageId)
                queues[agentId] = latest
            }
        }
        do {
            let response = try await client.send(
                AgentQueueWithdrawRequest(agentId: agentId, messageId: messageId))
            if response.withdrawn {
                var latest = queues[agentId] ?? state
                latest.items.removeAll { $0.id == messageId }
                queues[agentId] = latest
                return .withdrawn(response.item ?? row)
            }
            if let error = response.error, !error.isEmpty { return .failed(error) }
            return .notWithdrawn(reason: response.reason)
        } catch {
            return .failed(paseoStoreErrorText(error))
        }
    }

    /// Sends one row now, steering or interrupting the running turn. Returns nil when the row is
    /// dispatching or another command is in flight.
    public func promote(
        agentId: String, messageId: String, activeTurnBehavior: String
    ) async -> PromoteOutcome? {
        guard isSupported else { return nil }
        guard var state = queues[agentId], state.items.contains(where: { $0.id == messageId })
        else {
            return .notPromoted(reason: "not_found")
        }
        guard !state.isBusy(messageId) else { return nil }
        state.busy.insert(messageId)
        queues[agentId] = state
        defer {
            if var latest = queues[agentId] {
                latest.busy.remove(messageId)
                queues[agentId] = latest
            }
        }
        do {
            let response = try await client.send(
                AgentQueuePromoteRequest(
                    agentId: agentId, messageId: messageId,
                    activeTurnBehavior: activeTurnBehavior))
            if response.promoted { return .promoted }
            if let error = response.error, !error.isEmpty { return .failed(error) }
            return .notPromoted(reason: response.reason)
        } catch {
            return .failed(paseoStoreErrorText(error))
        }
    }
}

import Foundation

// The host's durable per-agent message queue. Source: upstream 6fffbb8c18
// (`packages/protocol/src/messages.ts`: `QueuedProviderSwitchSchema`,
// `QueuedMessageSenderSchema`, `QueuedAgentMessagePayloadSchema`, the `agent.queue.sync.*`
// collection schemas, `agent.queue.update`, `agent.queue.withdraw.request` and
// `agent.queue.promote.request`).
//
// Gated on `features.agentMessageQueue` (daemon 0.18.2). A daemon without the feature has no
// `agent.queue.*` RPCs and never sends these frames, so the client keeps its local queue instead
// (`MessageQueue` / `ComposerQueueStore`); every caller checks `ServerInfo.hasFeature` first.

/// The provider a queued message moves its agent to, with the settings chosen for it.
/// Sent by the provider-switch lane; decoded here so a row can name it.
public struct QueuedProviderSwitch: Sendable, Hashable, Codable {
    public var provider: String
    public var model: String?
    public var modeId: String?
    public var thinkingOptionId: String?
    public var providerOptions: [String: JSONValue]?

    public init(
        provider: String, model: String? = nil, modeId: String? = nil,
        thinkingOptionId: String? = nil, providerOptions: [String: JSONValue]? = nil
    ) {
        self.provider = provider
        self.model = model
        self.modeId = modeId
        self.thinkingOptionId = thinkingOptionId
        self.providerOptions = providerOptions
    }
}

/// Who or what queued a message. The user's own messages carry `.user`; another agent, an
/// agent notification or a change-request update names its origin so the row can say so.
public enum QueuedMessageSender: Sendable, Equatable, Decodable {
    case user
    case agentMessage(agentId: String, serverId: String?, title: String?)
    case agentNotification(
        agentId: String, serverId: String?, title: String?, event: String)
    case changeRequestUpdate(url: String)
    /// A sender kind this build does not know. Rendered without a label, never dropped.
    case unknown(kind: String)

    private enum K: String, CodingKey {
        case kind, agentId, serverId, title, event, url
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        let kind = try c.decode(String.self, forKey: .kind)
        switch kind {
        case "user":
            self = .user
        case "agent_message":
            self = .agentMessage(
                agentId: try c.decodeIfPresent(String.self, forKey: .agentId) ?? "",
                serverId: try c.decodeIfPresent(String.self, forKey: .serverId),
                title: try c.decodeIfPresent(String.self, forKey: .title))
        case "agent_notification":
            self = .agentNotification(
                agentId: try c.decodeIfPresent(String.self, forKey: .agentId) ?? "",
                serverId: try c.decodeIfPresent(String.self, forKey: .serverId),
                title: try c.decodeIfPresent(String.self, forKey: .title),
                event: try c.decodeIfPresent(String.self, forKey: .event) ?? "")
        case "change_request_update":
            self = .changeRequestUpdate(
                url: try c.decodeIfPresent(String.self, forKey: .url) ?? "")
        default:
            self = .unknown(kind: kind)
        }
    }
}

/// One row of an agent's host queue. `seq` orders the queue across all writers: the first row is
/// sent next. `held` on the row mirrors the queue's pause flag at the time the row was read; the
/// queue's own `meta.held` is authoritative for the banner.
public struct QueuedAgentMessage: Sendable, Equatable, Identifiable, Decodable {
    public enum State: Sendable, Equatable, Decodable {
        case queued
        case dispatching
        case unknown(String)

        public init(from decoder: Decoder) throws {
            let raw = try decoder.singleValueContainer().decode(String.self)
            switch raw {
            case "queued": self = .queued
            case "dispatching": self = .dispatching
            default: self = .unknown(raw)
            }
        }
    }

    public var id: String
    public var seq: Int
    public var enqueuedAt: String
    public var text: String
    public var attachments: [AgentAttachment]?
    public var sender: QueuedMessageSender
    public var held: Bool
    public var state: State
    /// When present, this message moves the agent to another provider before it runs.
    public var providerSwitch: QueuedProviderSwitch?

    public init(
        id: String, seq: Int, enqueuedAt: String, text: String,
        attachments: [AgentAttachment]? = nil, sender: QueuedMessageSender, held: Bool = false,
        state: State = .queued, providerSwitch: QueuedProviderSwitch? = nil
    ) {
        self.id = id
        self.seq = seq
        self.enqueuedAt = enqueuedAt
        self.text = text
        self.attachments = attachments
        self.sender = sender
        self.held = held
        self.state = state
        self.providerSwitch = providerSwitch
    }

    private enum K: String, CodingKey {
        case id, seq, enqueuedAt, text, attachments, sender, held, state, providerSwitch
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        id = try c.decode(String.self, forKey: .id)
        seq = try c.decodeIfPresent(Int.self, forKey: .seq) ?? 0
        enqueuedAt = try c.decodeIfPresent(String.self, forKey: .enqueuedAt) ?? ""
        text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        attachments = try c.decodeIfPresent([AgentAttachment].self, forKey: .attachments)
        sender = try c.decodeIfPresent(QueuedMessageSender.self, forKey: .sender) ?? .user
        held = try c.decodeIfPresent(Bool.self, forKey: .held) ?? false
        state = try c.decodeIfPresent(State.self, forKey: .state) ?? .queued
        providerSwitch = try c.decodeIfPresent(QueuedProviderSwitch.self, forKey: .providerSwitch)
    }
}

// MARK: - Sync wire

/// `{ epoch, afterSeq }`: where a subscriber left off.
public struct AgentQueueCursor: Sendable, Hashable, Encodable {
    public var epoch: String
    public var afterSeq: Int

    public init(epoch: String, afterSeq: Int) {
        self.epoch = epoch
        self.afterSeq = afterSeq
    }
}

/// The response's cursor description: whether it is a whole snapshot or the changes since ours.
public struct AgentQueueSyncMeta: Sendable, Equatable, Decodable {
    public var mode: String
    public var epoch: String
    public var headSeq: Int
    public var startSeq: Int?
    public var hasOlder: Bool?
    public var hasNewer: Bool?
    public var reason: String?

    public init(
        mode: String, epoch: String, headSeq: Int, startSeq: Int? = nil,
        hasOlder: Bool? = nil, hasNewer: Bool? = nil, reason: String? = nil
    ) {
        self.mode = mode
        self.epoch = epoch
        self.headSeq = headSeq
        self.startSeq = startSeq
        self.hasOlder = hasOlder
        self.hasNewer = hasNewer
        self.reason = reason
    }
}

/// The collection's own metadata: whether the host is waiting for Send now or the next prompt.
public struct AgentQueueMeta: Sendable, Equatable, Decodable {
    public var held: Bool

    public init(held: Bool) { self.held = held }
}

/// One versioned row. `seq` is the collection sequence at which this value became current.
public struct AgentQueueVersionedItem: Sendable, Equatable, Decodable {
    public var seq: Int
    public var value: QueuedAgentMessage

    public init(seq: Int, value: QueuedAgentMessage) {
        self.seq = seq
        self.value = value
    }
}

/// A versioned removal.
public struct AgentQueueRemoval: Sendable, Equatable, Decodable {
    public var id: String
    public var seq: Int

    public init(id: String, seq: Int) {
        self.id = id
        self.seq = seq
    }
}

public struct AgentQueueSnapshot: Sendable, Equatable, Decodable {
    public var items: [AgentQueueVersionedItem]
    public var meta: AgentQueueMeta?

    public init(items: [AgentQueueVersionedItem], meta: AgentQueueMeta? = nil) {
        self.items = items
        self.meta = meta
    }
}

/// Changes to the queue. A live `agent.queue.update` carries the same shape.
public struct AgentQueueDelta: Sendable, Equatable, Decodable {
    public var upserts: [AgentQueueVersionedItem]
    public var removals: [AgentQueueRemoval]
    public var meta: AgentQueueMeta?

    public init(
        upserts: [AgentQueueVersionedItem] = [], removals: [AgentQueueRemoval] = [],
        meta: AgentQueueMeta? = nil
    ) {
        self.upserts = upserts
        self.removals = removals
        self.meta = meta
    }
}

/// `agent.queue.sync.request`: nested `args` (upstream rejects a flat `agentId`), an optional
/// `subscribe: {}` to open the live subscription, and our cursor when catching up.
public struct AgentQueueSyncRequest: PaseoRequest {
    public static let type = "agent.queue.sync.request"
    public static let responseType = "agent.queue.sync.response"
    public var requestId = ""
    public var args: Args
    public var subscribe: Subscribe?
    public var sync: AgentQueueCursor?

    public struct Args: Sendable, Hashable, Encodable {
        public var agentId: String
        public init(agentId: String) { self.agentId = agentId }
    }

    /// An empty object asks for a subscription; the host assigns the id. Synthesized encoding
    /// writes `{}` when `subscriptionId` is nil.
    public struct Subscribe: Sendable, Hashable, Encodable {
        public var subscriptionId: String?
        public init(subscriptionId: String? = nil) { self.subscriptionId = subscriptionId }
    }

    public init(agentId: String, subscribe: Bool = false, sync: AgentQueueCursor? = nil) {
        self.args = Args(agentId: agentId)
        self.subscribe = subscribe ? Subscribe() : nil
        self.sync = sync
    }

    public struct Response: Decodable, Sendable {
        public var requestId: String
        public var subscriptionId: String?
        public var sync: AgentQueueSyncMeta?
        public var snapshot: AgentQueueSnapshot?
        public var delta: AgentQueueDelta?
        public var error: String?

        public init(
            requestId: String = "", subscriptionId: String? = nil,
            sync: AgentQueueSyncMeta? = nil, snapshot: AgentQueueSnapshot? = nil,
            delta: AgentQueueDelta? = nil, error: String? = nil
        ) {
            self.requestId = requestId
            self.subscriptionId = subscriptionId
            self.sync = sync
            self.snapshot = snapshot
            self.delta = delta
            self.error = error
        }
    }
}

/// Unsolicited `agent.queue.update`. Routed to one agent by its subscription id, because the
/// payload itself names no agent. The update is applied only when `prevSeq` matches what we
/// already hold; otherwise the store catches up with a sync request.
public struct AgentQueueUpdate: Sendable, Equatable, Decodable {
    public var subscriptionId: String?
    public var epoch: String
    public var prevSeq: Int
    public var seq: Int
    public var event: AgentQueueDelta

    public init(
        subscriptionId: String? = nil, epoch: String, prevSeq: Int, seq: Int,
        event: AgentQueueDelta
    ) {
        self.subscriptionId = subscriptionId
        self.epoch = epoch
        self.prevSeq = prevSeq
        self.seq = seq
        self.event = event
    }
}

/// `agent.queue.withdraw.request`: asks the host to remove one row. The host answers atomically:
/// `withdrawn` with the row it removed, or a `reason` (`not_found`, `already_dispatching`).
public struct AgentQueueWithdrawRequest: PaseoRequest {
    public static let type = "agent.queue.withdraw.request"
    public static let responseType = "agent.queue.withdraw.response"
    public var requestId = ""
    public var agentId: String
    public var messageId: String

    public init(agentId: String, messageId: String) {
        self.agentId = agentId
        self.messageId = messageId
    }

    public struct Response: Decodable, Sendable {
        public var requestId: String
        public var agentId: String
        public var messageId: String
        public var withdrawn: Bool
        public var item: QueuedAgentMessage?
        public var reason: String?
        public var error: String?

        public init(
            requestId: String = "", agentId: String = "", messageId: String = "",
            withdrawn: Bool, item: QueuedAgentMessage? = nil, reason: String? = nil,
            error: String? = nil
        ) {
            self.requestId = requestId
            self.agentId = agentId
            self.messageId = messageId
            self.withdrawn = withdrawn
            self.item = item
            self.reason = reason
            self.error = error
        }
    }
}

/// `agent.queue.promote.request`: sends one row now. `activeTurnBehavior` is `steer` or
/// `interrupt`; the host refuses `queue` here.
public struct AgentQueuePromoteRequest: PaseoRequest {
    public static let type = "agent.queue.promote.request"
    public static let responseType = "agent.queue.promote.response"
    public var requestId = ""
    public var agentId: String
    public var messageId: String
    public var activeTurnBehavior: String

    public init(agentId: String, messageId: String, activeTurnBehavior: String) {
        self.agentId = agentId
        self.messageId = messageId
        self.activeTurnBehavior = activeTurnBehavior
    }

    public struct Response: Decodable, Sendable {
        public var requestId: String
        public var agentId: String
        public var messageId: String
        public var promoted: Bool
        public var reason: String?
        public var error: String?

        public init(
            requestId: String = "", agentId: String = "", messageId: String = "",
            promoted: Bool, reason: String? = nil, error: String? = nil
        ) {
            self.requestId = requestId
            self.agentId = agentId
            self.messageId = messageId
            self.promoted = promoted
            self.reason = reason
            self.error = error
        }
    }
}

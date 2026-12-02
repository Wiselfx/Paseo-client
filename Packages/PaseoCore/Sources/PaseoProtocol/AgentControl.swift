import Foundation

// Agent control: create, mode/model/thinking switches, rename, archive, stop, attention.
// Source: messages.ts `CreateAgentRequestMessageSchema`, `AgentSessionConfigSchema`,
// `SetAgentModeRequestMessageSchema`, `SetAgentModelRequestMessageSchema`,
// `SetAgentThinkingRequestMessageSchema`, `UpdateAgentRequestMessageSchema`,
// `ArchiveAgentRequestMessageSchema`, `AgentActionResponsePayloadSchema`,
// `AgentCreatedStatusPayloadSchema`, `AgentCreateFailedStatusPayloadSchema`,
// `ClearAgentAttentionMessageSchema`, `ClearAgentAttentionResponseMessageSchema`,
// `AgentSnapshotPayloadSchema.attentionReason`.

// Source: messages.ts `AgentProviderNoticeSchema`

/// A notice the provider attaches to an accepted change: usually "staged for the next turn".
public struct AgentProviderNotice: Sendable, Hashable, Decodable {
    public enum Level: Sendable, Hashable {
        case info, warning, error
        case unknown(String)
    }

    public var level: Level
    public var message: String

    private enum K: String, CodingKey { case type, message }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        level = switch try c.decodeIfPresent(String.self, forKey: .type) {
        case "info": .info
        case "warning": .warning
        case "error": .error
        case let other?: .unknown(other)
        case nil: .unknown("")
        }
        message = try c.decode(String.self, forKey: .message)
    }
}

// Source: messages.ts `AgentActionResponsePayloadSchema`

/// Shared payload of `set_agent_mode_response`, `set_agent_model_response`,
/// `set_agent_thinking_response` and `update_agent_response`.
public struct AgentActionResponse: Decodable, Sendable {
    public var requestId: String
    public var agentId: String
    public var accepted: Bool
    public var error: String?
    public var notice: AgentProviderNotice?
}

// Source: messages.ts `AgentSessionConfigSchema`

/// `AgentSessionConfigSchema`. Reused for creation and (upstream) resume overrides.
public struct AgentSessionConfig: Encodable, Sendable {
    public var provider: String
    public var cwd: String
    public var modeId: String?
    public var model: String?
    public var thinkingOptionId: String?
    /// Provider feature values applied at creation (e.g. from an agent profile);
    /// `AgentSessionConfigSchema.featureValues`, messages.ts:511.
    public var featureValues: [String: JSONValue]?
    public var title: String?
    public var systemPrompt: String?

    public init(
        provider: String, cwd: String, modeId: String? = nil, model: String? = nil,
        thinkingOptionId: String? = nil, featureValues: [String: JSONValue]? = nil,
        title: String? = nil, systemPrompt: String? = nil
    ) {
        self.provider = provider
        self.cwd = cwd
        self.modeId = modeId
        self.model = model
        self.thinkingOptionId = thinkingOptionId
        self.featureValues = featureValues
        self.title = title
        self.systemPrompt = systemPrompt
    }
}

// Source: messages.ts `CreateAgentRequestMessageSchema`, `AgentCreatedStatusPayloadSchema`,
// `AgentCreateFailedStatusPayloadSchema`

/// Creates one agent, optionally with its first prompt, inside an existing workspace.
///
/// The daemon answers on the `status` stream with `agent_created` or `agent_create_failed`, both
/// correlated by `requestId`; `Response` decodes either. This is the fallback: when the daemon
/// advertises `features.creationLifecycle`, `CreateAgentModernRequest` is used instead.
public struct CreateAgentRequest: PaseoRequest {
    public static let type = "create_agent_request"
    public static let responseType = "status"
    public var requestId = ""
    public var config: AgentSessionConfig
    public var initialPrompt: String?
    /// Placement. Omitting it uses the caller's workspace; `cwd` still decides the runtime.
    public var workspaceId: String?
    public var labels: [String: String]?
    /// Structured attachments, e.g. the `chat_history` fork seed (M7h). Encoded flat next to
    /// `initialPrompt`, omitting the key when nil.
    public var attachments: [AgentAttachment]?
    /// Identifies one creation operation (1-512 chars). A retry of the same operation must reuse it so
    /// the daemon joins the in-flight creation instead of making a second agent. Omitted when nil.
    /// Upstream: packages/protocol/src/messages.ts:1865 (`CreateAgentRequestMessageSchema.idempotencyKey`).
    /// Upstream sends it on this legacy request only when there is no prompt: see
    /// packages/client/src/creation/index.ts:99-108 (`legacyAgent`).
    public var idempotencyKey: String?
    /// Id of the first message, reused across retries of the same attempt. Omitted when nil.
    /// Upstream: packages/protocol/src/messages.ts:1874 (`clientMessageId`).
    public var clientMessageId: String?

    public init(
        config: AgentSessionConfig, initialPrompt: String? = nil, workspaceId: String? = nil,
        labels: [String: String]? = nil, attachments: [AgentAttachment]? = nil
    ) {
        self.config = config
        self.initialPrompt = initialPrompt
        self.workspaceId = workspaceId
        self.labels = labels
        self.attachments = attachments
    }

    /// Either `agent_created` (with `agent`) or `agent_create_failed` (with `error`).
    public struct Response: Decodable, Sendable {
        public var status: String
        public var requestId: String
        public var agentId: String?
        public var agent: AgentSnapshot?
        public var error: String?
        public var errorCode: String?
    }
}

// Source: messages.ts `AgentCreateRequestSchema` (messages.ts:1896-1903), `AgentCreateResponseSchema`
// (messages.ts:5368-5378)

/// The modern create path, used when the daemon advertises `features.creationLifecycle`
/// (`docs/hub.md`, "Creation"): the caller owns the `idempotencyKey`, so a create whose answer was
/// lost is replayed as the same operation instead of making a second agent. Upstream:
/// packages/client/src/creation/index.ts:149-153 (modern vs legacy), :160-171 (`submit`), :183-199
/// (the legacy request keeps its prompt and drops the key).
///
/// Creation milestones (`creation.subscribe`, `agent.create.update`) are not observed: the answer
/// carries the agent, and a create that never answers is retried with the same key.
public struct CreateAgentModernRequest: PaseoRequest {
    public static let type = "agent.create.request"
    public static let responseType = "agent.create.response"
    public var requestId = ""
    /// Identifies one creation operation (1-512 chars). Required here: reusing it on a retry is the
    /// whole point of this path. Upstream: messages.ts:1865.
    public var idempotencyKey: String
    public var config: AgentSessionConfig
    public var initialPrompt: String?
    public var workspaceId: String?
    public var labels: [String: String]?
    public var attachments: [AgentAttachment]?
    /// Id of the first message, reused across retries of the same attempt. Upstream: messages.ts:1874.
    public var clientMessageId: String?
    /// Ask the daemon to stream this socket an `agent.create.update` per milestone. Upstream sends
    /// `true` on every create (`creation/index.ts:163-166`); the events are ignored here.
    public var subscribe: Bool?

    public init(
        idempotencyKey: String, config: AgentSessionConfig, initialPrompt: String? = nil,
        workspaceId: String? = nil, labels: [String: String]? = nil,
        attachments: [AgentAttachment]? = nil, clientMessageId: String? = nil,
        subscribe: Bool? = true
    ) {
        self.idempotencyKey = idempotencyKey
        self.config = config
        self.initialPrompt = initialPrompt
        self.workspaceId = workspaceId
        self.labels = labels
        self.attachments = attachments
        self.clientMessageId = clientMessageId
        self.subscribe = subscribe
    }

    /// `agent` on success, `error` on failure; one of them is always set.
    public struct Response: Decodable, Sendable {
        public var requestId: String
        public var agent: AgentSnapshot?
        public var error: String?
    }
}

// Source: messages.ts `SetAgentModeRequestMessageSchema`

/// One bundle of live-agent settings (`AgentConfigApplySchema`). An omitted field is left alone;
/// `null` on model/thinking clears it. Used by the in-chat provider switch to forward settings
/// edited while a switch was in flight (`ProviderSwitchStore.editedSettings`).
public struct AgentConfigApply: Encodable, Sendable {
    public var modelId: String?
    public var modeId: String?
    public var thinkingOptionId: String?
    /// `featureValues` (legacy profile field) mapped to an options patch by the daemon; this
    /// client sends `options` directly.
    public var options: [String: JSONValue]?
    /// When true and `modelId` is nil, `modelId` is encoded as an explicit null (clear the
    /// override). A nil `modelId` with this false is omitted, leaving the live model alone.
    public var clearsModel: Bool

    public init(
        modelId: String? = nil, modeId: String? = nil, thinkingOptionId: String? = nil,
        options: [String: JSONValue]? = nil, clearsModel: Bool = false
    ) {
        self.modelId = modelId
        self.modeId = modeId
        self.thinkingOptionId = thinkingOptionId
        self.options = options
        self.clearsModel = clearsModel
    }

    private enum CodingKeys: String, CodingKey {
        case modelId, modeId, thinkingOptionId, options
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        // The schema is `z.string().nullable()`: an explicit null clears, an omitted key leaves
        // the current model. Synthesized encoding cannot express that difference.
        if let modelId {
            try c.encode(modelId, forKey: .modelId)
        } else if clearsModel {
            try c.encodeNil(forKey: .modelId)
        }
        try c.encodeIfPresent(modeId, forKey: .modeId)
        try c.encodeIfPresent(thinkingOptionId, forKey: .thinkingOptionId)
        try c.encodeIfPresent(options, forKey: .options)
    }
}

/// Source: messages.ts `AgentConfigApplyRequestMessageSchema` (`agent.config.apply.request`).
public struct AgentConfigApplyRequest: PaseoRequest {
    public static let type = "agent.config.apply.request"
    public static let responseType = "agent.config.apply.response"
    public var requestId = ""
    public var agentId: String
    public var config: AgentConfigApply
    /// See `SetAgentModeRequest.expectedProvider`.
    public var expectedProvider: String?

    public init(agentId: String, config: AgentConfigApply, expectedProvider: String? = nil) {
        self.agentId = agentId
        self.config = config
        self.expectedProvider = expectedProvider
    }

    public typealias Response = AgentActionResponse
}

public struct SetAgentModeRequest: PaseoRequest {
    public static let type = "set_agent_mode_request"
    public static let responseType = "set_agent_mode_response"
    public var requestId = ""
    public var agentId: String
    /// Mode ids are provider-defined and may be URIs; never shorten them.
    public var modeId: String
    /// The provider this control was resolved against. Sent only when the daemon supports
    /// in-chat switching, so a control tapped just as the agent switches provider is rejected
    /// instead of moving the new provider's mode. Source: messages.ts:2248.
    public var expectedProvider: String?
    public init(agentId: String, modeId: String, expectedProvider: String? = nil) {
        self.agentId = agentId
        self.modeId = modeId
        self.expectedProvider = expectedProvider
    }
    public typealias Response = AgentActionResponse
}

// Source: messages.ts `SetAgentModelRequestMessageSchema`

public struct SetAgentModelRequest: PaseoRequest {
    public static let type = "set_agent_model_request"
    public static let responseType = "set_agent_model_response"
    public var requestId = ""
    public var agentId: String
    /// `null` clears the override and falls back to the provider default.
    public var modelId: String?
    /// See `SetAgentModeRequest.expectedProvider`.
    public var expectedProvider: String?
    public init(agentId: String, modelId: String?, expectedProvider: String? = nil) {
        self.agentId = agentId
        self.modelId = modelId
        self.expectedProvider = expectedProvider
    }

    public typealias Response = AgentActionResponse

    private enum K: String, CodingKey { case requestId, agentId, modelId, expectedProvider }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: K.self)
        // A hand-written encoder must carry the correlation id too: without it the daemon rejects
        // the frame as invalid and never answers, so the caller waits for its timeout.
        try c.encode(requestId, forKey: .requestId)
        try c.encode(agentId, forKey: .agentId)
        // The schema is `z.string().nullable()`: the key must be present even when clearing.
        if let modelId { try c.encode(modelId, forKey: .modelId) } else { try c.encodeNil(forKey: .modelId) }
        if let expectedProvider { try c.encode(expectedProvider, forKey: .expectedProvider) }
    }
}

// Source: messages.ts `SetAgentThinkingRequestMessageSchema`

public struct SetAgentThinkingRequest: PaseoRequest {
    public static let type = "set_agent_thinking_request"
    public static let responseType = "set_agent_thinking_response"
    public var requestId = ""
    public var agentId: String
    /// `null` clears the override.
    public var thinkingOptionId: String?
    /// See `SetAgentModeRequest.expectedProvider`.
    public var expectedProvider: String?
    public init(agentId: String, thinkingOptionId: String?, expectedProvider: String? = nil) {
        self.agentId = agentId
        self.thinkingOptionId = thinkingOptionId
        self.expectedProvider = expectedProvider
    }

    public typealias Response = AgentActionResponse

    private enum K: String, CodingKey { case requestId, agentId, thinkingOptionId, expectedProvider }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: K.self)
        // See SetAgentModelRequest: a hand-written encoder drops `requestId` unless it encodes it.
        try c.encode(requestId, forKey: .requestId)
        try c.encode(agentId, forKey: .agentId)
        if let thinkingOptionId {
            try c.encode(thinkingOptionId, forKey: .thinkingOptionId)
        } else {
            try c.encodeNil(forKey: .thinkingOptionId)
        }
        if let expectedProvider { try c.encode(expectedProvider, forKey: .expectedProvider) }
    }
}

// Source: messages.ts `UpdateAgentRequestMessageSchema`

/// Rename (`name`) and/or merge labels (send only the keys to change).
public struct UpdateAgentRequest: PaseoRequest {
    public static let type = "update_agent_request"
    public static let responseType = "update_agent_response"
    public var requestId = ""
    public var agentId: String
    public var name: String?
    public var labels: [String: String]?
    public init(agentId: String, name: String? = nil, labels: [String: String]? = nil) {
        self.agentId = agentId
        self.name = name
        self.labels = labels
    }
    public typealias Response = AgentActionResponse
}

// Source: messages.ts `AgentDetachRequestMessageSchema`, `AgentDetachResponseMessageSchema`

/// Promotes a managed subagent: the daemon clears the `paseo.parent-agent-id` label and the
/// child continues as a standalone agent (upstream `AgentDetachRequestMessageSchema`,
/// messages.ts:2151-2161). Only hosts advertising `features.agentDetach` accept it.
public struct AgentDetachRequest: PaseoRequest {
    public static let type = "agent.detach.request"
    public static let responseType = "agent.detach.response"
    public var requestId = ""
    public var agentId: String
    public init(agentId: String) { self.agentId = agentId }

    public typealias Response = AgentActionResponse
}

// Source: messages.ts `ArchiveAgentRequestMessageSchema`, `AgentArchivedMessageSchema`

/// Soft delete. There is no dedicated response message: the daemon broadcasts `agent_archived`,
/// correlated by `requestId`, and that is what resolves this request.
public struct ArchiveAgentRequest: PaseoRequest {
    public static let type = "archive_agent_request"
    public static let responseType = "agent_archived"
    public var requestId = ""
    public var agentId: String
    public init(agentId: String) { self.agentId = agentId }

    public struct Response: Decodable, Sendable {
        public var agentId: String
        public var archivedAt: String
        public var requestId: String?
    }
}

// Source: messages.ts `ClearAgentAttentionMessageSchema`, `ClearAgentAttentionResponseMessageSchema`

/// Clears unread attention for one agent. Deliberate focus does this; merely loading the runtime
/// does not. The daemon also pushes the cleared snapshots on the response.
public struct ClearAgentAttentionRequest: PaseoRequest {
    public static let type = "clear_agent_attention"
    public static let responseType = "clear_agent_attention_response"
    public var requestId = ""
    public var agentId: String
    public init(agentId: String) { self.agentId = agentId }

    public struct Response: Decodable, Sendable {
        public var requestId: String
        public var agents: [AgentSnapshot]
    }
}

// Source: messages.ts `AgentSnapshotPayloadSchema.attentionReason`

/// Why the agent list shows an unread badge.
public enum AgentAttention: Sendable, Hashable {
    case finished, error, permission
    case unknown(String)

    public init?(wire: String?) {
        switch wire {
        case "finished": self = .finished
        case "error": self = .error
        case "permission": self = .permission
        case let other?: self = .unknown(other)
        case nil: return nil
        }
    }
}

extension AgentSnapshot {
    /// Typed `attentionReason`, only while the daemon still flags the agent as unread.
    public var attention: AgentAttention? {
        if requiresAttention == false { return nil }
        return AgentAttention(wire: attentionReason)
    }
}

extension Array where Element == AgentSnapshot {
    /// Agents with an unread badge, newest activity first (the list is already sorted).
    public var needingAttention: [AgentSnapshot] { filter { $0.attention != nil } }
}

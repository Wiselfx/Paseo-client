import Foundation

// In-chat provider switching. Source: messages.ts
// `AgentProviderSwitchRequestSchema` / `AgentProviderSwitchResponseMessageSchema` (v0.18.0)
// and `agent-types.ts` `ProviderSwitchTimelineItem`.
//
// COMPAT: everything here arrived in daemon v0.18.0 behind `features.providerSwitching`. A
// 0.17.4 daemon has neither the request nor the timeline item, so callers gate on
// `ServerInfo.hasFeature("providerSwitching")` and never advertise a behaviour they cannot run.

/// Wire name for the `provider_switch` timeline item. The daemon omits those items from
/// timelines sent to clients that do not advertise it (`CLIENT_CAPS.timelineProviderSwitches`,
/// client-capabilities.ts), so the capability is advertised only by the same change that renders
/// the marker.
public let providerSwitchTimelineCapability = "timeline_provider_switches"

/// `agent.provider.switch.request`: send a prompt through another provider and keep this chat.
/// The daemon copies the conversation context into the new provider session (or resumes it),
/// replies with the updated agent snapshot, and appends a `provider_switch` timeline item.
public struct AgentProviderSwitchRequest: PaseoRequest {
    public static let type = "agent.provider.switch.request"
    public static let responseType = "agent.provider.switch.response"
    public var requestId = ""
    public var agentId: String
    /// The provider the next turn runs on.
    public var provider: String
    /// `null` clears the override and takes the provider default.
    public var model: String?
    public var modeId: String?
    public var thinkingOptionId: String?
    /// Provider feature values (e.g. `fast_mode`) for the new session.
    public var providerOptions: [String: JSONValue]?
    public var text: String
    /// Client-generated id; the daemon echoes it on the pending user_message row.
    public var messageId: String
    /// Inline base64 images, as on `SendAgentMessageRequest`.
    public var images: [ImageAttachment]?
    /// Structured attachments; the schema requires the key, so an empty send carries `[]`.
    public var attachments: [AgentAttachment]
    /// `"queue"` when the switch must wait for the running turn to end; omitted otherwise. Only
    /// send it when the daemon advertises `features.agentMessageQueue`: an older daemon ignores
    /// the field and refuses a switch while the agent runs (`messages.ts:2510`).
    public var activeTurnBehavior: String?

    public init(
        agentId: String, provider: String, text: String, messageId: String,
        model: String? = nil, modeId: String? = nil, thinkingOptionId: String? = nil,
        providerOptions: [String: JSONValue]? = nil, images: [ImageAttachment]? = nil,
        attachments: [AgentAttachment] = [], activeTurnBehavior: String? = nil
    ) {
        self.agentId = agentId
        self.provider = provider
        self.text = text
        self.messageId = messageId
        self.model = model
        self.modeId = modeId
        self.thinkingOptionId = thinkingOptionId
        self.providerOptions = providerOptions
        self.images = images
        self.attachments = attachments
        self.activeTurnBehavior = activeTurnBehavior
    }

    /// `agent` is the updated snapshot (new provider/model/mode) on success; `error` says why a
    /// rejected switch changed nothing.
    public struct Response: Decodable, Sendable {
        public var requestId: String
        public var agentId: String
        public var accepted: Bool
        public var agent: AgentSnapshot?
        public var error: String?
        /// `"queued"` when the daemon holds the switch until the running turn ends. The switch
        /// has not committed yet, so `agent` is still the pre-switch snapshot.
        public var deliveryStatus: String?

        public init(
            requestId: String, agentId: String, accepted: Bool,
            agent: AgentSnapshot? = nil, error: String? = nil, deliveryStatus: String? = nil
        ) {
            self.requestId = requestId
            self.agentId = agentId
            self.accepted = accepted
            self.agent = agent
            self.error = error
            self.deliveryStatus = deliveryStatus
        }
    }
}

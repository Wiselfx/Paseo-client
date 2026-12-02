import Foundation
import Observation
import PaseoProtocol

/// The provider/model/mode a user has staged for the next message, before it is sent.
/// Mirrors upstream `composer/provider-switch/store.ts` `StagedProviderSwitch`: provider is
/// required; the rest are the values the new session starts with.
public struct StagedProviderSwitch: Sendable, Equatable {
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

/// Per-agent staging for in-chat provider switching (daemon v0.18.0, `features.providerSwitching`).
///
/// A staged switch is shown by the composer ("Switching to {provider} on next message" when idle,
/// "Will switch to {provider} after this turn" while running) and is consumed by the next send,
/// which goes out as `agent.provider.switch.request` instead of `send_agent_message_request`.
///
/// Nothing here is advertised or visible on a daemon without the feature: `isSupported` stays
/// false and `effective(...)` always returns nil.
@MainActor @Observable
public final class ProviderSwitchStore {
    /// Staged drafts by agent id. One entry per agent at most.
    public private(set) var stagedByAgent: [String: StagedProviderSwitch] = [:]
    /// Outstanding switch requests by agent id. A nested count, like upstream's `inFlightByKey`,
    /// so two overlapping switches settle independently.
    private var inFlightByAgent: [String: Int] = [:]

    /// `features.providerSwitching` on the connected daemon.
    public private(set) var isSupported = false
    /// `features.agentMessageQueue`: a switch can be queued behind the running turn. Without it the
    /// picker is disabled while the agent runs.
    public private(set) var supportsQueuedSwitch = false

    public init() {}

    /// Called once per `server_info` and when a conversation opens.
    public func update(serverInfo: ServerInfo?) {
        isSupported = serverInfo?.supportsProviderSwitching == true
        supportsQueuedSwitch = serverInfo?.supportsAgentMessageQueue == true
    }

    public func staged(for agentId: String) -> StagedProviderSwitch? {
        stagedByAgent[agentId]
    }

    /// Stages a switch, replacing any earlier draft and refreshing in-flight bookkeeping.
    public func stage(_ draft: StagedProviderSwitch, for agentId: String) {
        guard isSupported else { return }
        stagedByAgent[agentId] = draft
    }

    /// Mutates an existing draft. No-op when the agent has none.
    public func patch(
        for agentId: String, _ update: (inout StagedProviderSwitch) -> Void
    ) {
        guard var draft = stagedByAgent[agentId] else { return }
        update(&draft)
        stagedByAgent[agentId] = draft
    }

    /// Removes a draft (the user picked the live provider again, or the switch committed).
    public func clear(for agentId: String) {
        stagedByAgent[agentId] = nil
    }

    /// Removes the draft only if it is still exactly the one that was sent. A newer choice made
    /// while the request was in flight survives, as upstream's `settle(... sentDraft)`.
    public func settle(_ sentDraft: StagedProviderSwitch, for agentId: String) {
        guard stagedByAgent[agentId] == sentDraft else { return }
        stagedByAgent[agentId] = nil
    }

    /// The draft that changes the next send, or nil when it names the provider already running.
    /// Gated on the feature so a 0.17.4 host can never stage or send one.
    public func effective(for agentId: String, liveProvider: String?) -> StagedProviderSwitch? {
        guard isSupported, let draft = stagedByAgent[agentId] else { return nil }
        if let liveProvider, draft.provider == liveProvider { return nil }
        return draft
    }

    /// The picker is available whenever the feature is on; mid-turn it needs the queue feature
    /// (lane host-queues). Until that lands, a running agent disables provider picking.
    public func isPickerEnabled(isRunning: Bool) -> Bool {
        isSupported && (!isRunning || supportsQueuedSwitch)
    }

    /// `expectedProvider` for a live settings request: the provider the value was resolved
    /// against, so a control tapped across a switch cannot hit the new provider. Nil (key omitted)
    /// unless the daemon supports switching and knows the live provider.
    public func expectedProvider(liveProvider: String?) -> String? {
        guard isSupported else { return nil }
        return liveProvider
    }

    public func beginSwitch(for agentId: String) {
        inFlightByAgent[agentId, default: 0] += 1
    }

    public func endSwitch(for agentId: String) {
        guard let count = inFlightByAgent[agentId], count > 0 else { return }
        if count == 1 {
            inFlightByAgent[agentId] = nil
        } else {
            inFlightByAgent[agentId] = count - 1
        }
    }

    public func isInFlight(for agentId: String) -> Bool {
        (inFlightByAgent[agentId] ?? 0) > 0
    }
}

import Foundation
import Observation
import PaseoProtocol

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

    /// Settles a committed switch the way upstream's `settleCommittedProviderSwitch` does: the
    /// sent draft is cleared, and a newer draft that edits the provider which just became live is
    /// turned into the settings bundle to apply to it (then cleared). A newer draft naming another
    /// provider survives for the next send. Returns nil when there is nothing to apply.
    public func settleCommitted(
        _ sentDraft: StagedProviderSwitch, for agentId: String, liveProvider: String?
    ) -> AgentConfigApply? {
        settle(sentDraft, for: agentId)
        guard let remaining = stagedByAgent[agentId],
            let liveProvider, remaining.provider == liveProvider
        else { return nil }
        let bundle = Self.editedSettings(sent: sentDraft, edited: remaining)
        stagedByAgent[agentId] = nil
        return bundle
    }

    /// Only the fields a newer draft changed. A null mode or thinking option does not clear the
    /// live setting (upstream `buildEditedSettingsBundle` requires a non-null value); a changed
    /// model does, because the request's model key is nullable.
    nonisolated static func editedSettings(
        sent: StagedProviderSwitch, edited: StagedProviderSwitch
    ) -> AgentConfigApply? {
        var config = AgentConfigApply()
        var hasChanges = false
        if edited.model != sent.model {
            config.modelId = edited.model
            hasChanges = true
        }
        if edited.modeId != sent.modeId, let modeId = edited.modeId {
            config.modeId = modeId
            hasChanges = true
        }
        if edited.thinkingOptionId != sent.thinkingOptionId, let thinking = edited.thinkingOptionId {
            config.thinkingOptionId = thinking
            hasChanges = true
        }
        if let patch = optionsPatch(sent: sent.providerOptions, edited: edited.providerOptions) {
            config.options = patch
            hasChanges = true
        }
        return hasChanges ? config : nil
    }

    /// Provider-option keys whose value differs from what was sent, like upstream's
    /// `diffProviderOptions`. Nil when nothing changed.
    nonisolated static func optionsPatch(
        sent: [String: JSONValue]?, edited: [String: JSONValue]?
    ) -> [String: JSONValue]? {
        guard let edited else { return nil }
        let previous = sent ?? [:]
        var patch: [String: JSONValue] = [:]
        for (key, value) in edited where previous[key] != value {
            patch[key] = value
        }
        return patch.isEmpty ? nil : patch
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

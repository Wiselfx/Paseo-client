#if canImport(UIKit)
import Foundation
import PaseoProtocol

/// A profile with its blank fields resolved away, and the values it writes into a composer.
///
/// Storage keeps every field optional and lets the user clear one to an empty string, so applying
/// has to know the difference between "set this" and "leave whatever is there alone". Port of
/// upstream `materializeAgentProfile` (`packages/app/src/agent-profiles/internal/materialize-profile.ts`).
struct ResolvedAgentProfile: Equatable, Sendable {
    var provider: String
    /// Nil when the profile names no model, meaning "leave the model alone" / "use the default".
    var modelId: String?
    var modeId: String?
    var thinkingOptionId: String?
    var options: [String: JSONValue]
    /// Creation-only; ignored when applying to a running agent.
    var systemPrompt: String?
}

/// What a running agent can take from a profile. Provider and system prompt are absent because a
/// live agent cannot change either. Port of upstream `toAgentConfigApply`.
struct AgentProfileAgentApply: Equatable, Sendable {
    var modelId: String?
    var modeId: String?
    var thinkingOptionId: String?
    var options: [String: JSONValue]
}

/// A model row's create-profile seed, matching upstream's `AgentProfileSeed`.
struct AgentProfileSeed: Equatable, Sendable {
    var provider: String
    var modelId: String
    var name: String
}

/// The selection rules behind the model picker's Profiles section. Kept pure and free of the
/// store so they can be tested without a host.
///
/// Sources: `packages/app/src/agent-profiles/internal/applicable-profiles.ts`,
/// `materialize-profile.ts`, and `packages/app/src/provider-selection/resolve-agent-form.ts`
/// (`applyProfile`).
enum AgentProfilesPickerModel {
    /// Profiles a composer can offer: those naming a provider it can run, one per id. The daemon
    /// stores whatever list it is given, so a hand-edited config can repeat an id; the first entry
    /// wins, which keeps every surface that keys on the id unique.
    static func applicable(
        _ profiles: [AgentProfile], availableProviders: [String]
    ) -> [AgentProfile] {
        let available = Set(availableProviders)
        var seen = Set<String>()
        var result: [AgentProfile] = []
        for profile in profiles {
            guard available.contains(profile.provider), !seen.contains(profile.id) else { continue }
            seen.insert(profile.id)
            result.append(profile)
        }
        return result
    }

    /// Trims every text field and turns a blank one into nil, so an empty string can never be
    /// written as a model id or mode. Options fall back to the legacy `featureValues` field.
    static func materialize(_ profile: AgentProfile) -> ResolvedAgentProfile {
        ResolvedAgentProfile(
            provider: profile.provider.trimmingCharacters(in: .whitespacesAndNewlines),
            modelId: trimmed(profile.model),
            modeId: trimmed(profile.modeId),
            thinkingOptionId: trimmed(profile.thinkingOptionId),
            options: profile.options ?? profile.featureValues ?? [:],
            systemPrompt: trimmed(profile.systemPrompt))
    }

    /// The bundle for a running agent. A mode the agent does not offer is dropped rather than
    /// resetting the agent's mode (`reconcileMaterializedProfileMode`). Nil when the mode list is
    /// unknown, so a profile is never applied against a catalogue that has not arrived.
    static func agentApply(
        _ profile: ResolvedAgentProfile, availableModeIds: [String]?
    ) -> AgentProfileAgentApply? {
        guard let availableModeIds else { return nil }
        return AgentProfileAgentApply(
            modelId: profile.modelId,
            modeId: profile.modeId.flatMap { availableModeIds.contains($0) ? $0 : nil },
            thinkingOptionId: profile.thinkingOptionId,
            options: profile.options)
    }

    /// The values a draft picks after applying a profile. A model or mode the provider no longer
    /// offers falls back to the provider default (a blank model means the default too). A named
    /// thinking level is kept as-is, as upstream does; a blank one resets to the model default.
    static func draftResolution(
        _ profile: ResolvedAgentProfile,
        provider: String,
        modelIds: [String],
        defaultModelId: String?,
        modeIds: [String],
        defaultModeId: String?,
        defaultThinkingId: String?
    ) -> ResolvedAgentProfile {
        ResolvedAgentProfile(
            provider: provider,
            modelId: resolved(profile.modelId, available: modelIds, fallback: defaultModelId),
            modeId: resolved(profile.modeId, available: modeIds, fallback: defaultModeId),
            thinkingOptionId: profile.thinkingOptionId ?? defaultThinkingId,
            options: profile.options,
            systemPrompt: profile.systemPrompt)
    }

    // MARK: Helpers

    private static func resolved(
        _ named: String?, available: [String], fallback: String?
    ) -> String? {
        guard let named, available.contains(named) else { return fallback }
        return named
    }

    private static func trimmed(_ value: String?) -> String? {
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }
}
#endif

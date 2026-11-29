#if canImport(UIKit)
import PaseoStore

/// The one-line résumé and the labels a search matches, resolved from the catalogue. Every label
/// falls back to the stored id, so a row stays readable while the provider catalogue is offline,
/// or when the daemon no longer ships the model the profile names.
/// Source: `packages/app/src/agent-profiles/internal/profile-summary.ts`.
@MainActor
enum AgentProfileSummary {
    /// The profile's provider switches, whether it stores them in the current `options` field or
    /// the older `featureValues` one.
    static func options(_ profile: AgentProfile) -> [String: JSONValue] {
        profile.options ?? profile.featureValues ?? [:]
    }

    static func featureCount(_ profile: AgentProfile) -> Int {
        options(profile).count
    }

    /// Provider, model, mode, thinking, feature count and system-prompt markers, in upstream's
    /// order. Note text is shown on its own line, not in this list.
    static func tags(_ profile: AgentProfile, catalog: AgentControlStore?) -> [String] {
        var tags: [String] = []
        let providerLabel =
            catalog?.provider(profile.provider)?.label ?? profile.provider
        tags.append(providerLabel)
        if let model = profile.model, !model.isEmpty {
            tags.append(catalog?.models(forProvider: profile.provider).first { $0.id == model }?.label ?? model)
        }
        if let modeId = profile.modeId, !modeId.isEmpty {
            tags.append(catalog?.modes(forProvider: profile.provider).first { $0.id == modeId }?.label ?? modeId)
        }
        if let thinkingId = profile.thinkingOptionId, !thinkingId.isEmpty {
            let effectiveModel =
                profile.model ?? catalog?.defaultModel(forProvider: profile.provider)?.id
            let options = effectiveModel.map {
                catalog?.thinkingOptions(forProvider: profile.provider, modelId: $0) ?? []
            } ?? []
            tags.append(options.first { $0.id == thinkingId }?.label ?? thinkingId)
        }
        let count = featureCount(profile)
        if count > 0 {
            tags.append(count == 1 ? "1 feature" : "\(count) features")
        }
        if let systemPrompt = profile.systemPrompt,
            !systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        {
            tags.append("System prompt")
        }
        return tags
    }

    static func line(_ profile: AgentProfile, catalog: AgentControlStore?) -> String {
        tags(profile, catalog: catalog).joined(separator: " · ")
    }
}
#endif

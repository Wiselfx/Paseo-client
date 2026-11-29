#if canImport(UIKit)
import Foundation
import PaseoProtocol
import PaseoStore

/// What a draft composer can list slash commands for, before its agent exists.
///
/// Upstream `DraftCommandTarget` (`agent-commands/use-query.ts:26-30`): a draft's agent id is a
/// draft key the daemon does not know, so a draft lists commands by the config it would create an
/// agent with, and lists none at all until that config is complete.
enum DraftCommandTarget: Hashable {
    case ready(AgentDraftConfig)
    case needsProject
    case needsProvider
}

extension DraftSession {
    /// The draft's command target from its current picks.
    /// Upstream `buildDraftCommandTarget` (`provider-selection/provider-selection.ts:331-358`).
    func commandTarget(catalog: AgentControlStore) -> DraftCommandTarget {
        let trimmedCwd = cwd.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedCwd.isEmpty else { return .needsProject }
        guard let providerId else { return .needsProvider }

        // A mode goes only when the provider offers modes: upstream sends `modeId` only when
        // `modeOptions.length > 0`, so a draft never pins a provider to a mode it does not have.
        let mode = catalog.modes(forProvider: providerId).isEmpty
            ? nil : Self.nonEmpty(modeId)
        let features = (featureValues?.isEmpty ?? true) ? nil : featureValues
        return .ready(
            AgentDraftConfig(
                provider: providerId,
                cwd: trimmedCwd,
                modeId: mode,
                model: Self.nonEmpty(modelId),
                thinkingOptionId: Self.nonEmpty(thinkingOptionId),
                featureValues: features))
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
#endif

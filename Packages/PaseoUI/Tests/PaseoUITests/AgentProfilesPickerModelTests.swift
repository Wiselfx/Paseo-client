#if canImport(UIKit)
import PaseoProtocol
import Testing

@testable import PaseoUI

/// The model picker's profile selection rules: which profiles a composer offers, what a profile
/// becomes when applied to a running agent or a draft, and what happens when its provider or
/// choices are no longer in the catalogue. Ports of upstream's `applicable-profiles` and
/// `materialize-profile` behaviour (`agent-profiles/internal/*.test.ts`).
struct AgentProfilesPickerModelTests {
    private static func profile(
        id: String,
        provider: String = "claude",
        model: String? = nil,
        modeId: String? = nil,
        thinkingOptionId: String? = nil,
        options: [String: JSONValue]? = nil,
        featureValues: [String: JSONValue]? = nil,
        systemPrompt: String? = nil
    ) -> AgentProfile {
        AgentProfile(
            id: id, name: id, provider: provider, model: model, modeId: modeId,
            thinkingOptionId: thinkingOptionId, featureValues: featureValues, options: options,
            systemPrompt: systemPrompt)
    }

    // MARK: Applicable

    @Test func applicableKeepsOnlyRunnableProvidersInOrder() {
        let profiles = [
            Self.profile(id: "a", provider: "claude"),
            Self.profile(id: "b", provider: "codex"),
            Self.profile(id: "c", provider: "claude"),
        ]
        let offered = AgentProfilesPickerModel.applicable(
            profiles, availableProviders: ["claude"])
        #expect(offered.map(\.id) == ["a", "c"])
    }

    @Test func applicableKeepsTheFirstEntryForADuplicatedId() {
        let profiles = [
            Self.profile(id: "same", provider: "codex", model: "first"),
            Self.profile(id: "same", provider: "claude", model: "second"),
        ]
        let offered = AgentProfilesPickerModel.applicable(
            profiles, availableProviders: ["codex", "claude"])
        #expect(offered.count == 1)
        #expect(offered.first?.model == "first")
    }

    // MARK: Materialize

    @Test func materializeTrimsAndDropsBlankFields() {
        let resolved = AgentProfilesPickerModel.materialize(
            Self.profile(
                id: "p", model: "  ", modeId: " plan ", thinkingOptionId: "",
                systemPrompt: "  focus  "))
        #expect(resolved.modelId == nil)
        #expect(resolved.modeId == "plan")
        #expect(resolved.thinkingOptionId == nil)
        #expect(resolved.systemPrompt == "focus")
    }

    @Test func materializeFallsBackToLegacyFeatureValues() {
        let legacy = AgentProfilesPickerModel.materialize(
            Self.profile(id: "legacy", featureValues: ["fast_mode": .bool(true)]))
        #expect(legacy.options == ["fast_mode": .bool(true)])

        let current = AgentProfilesPickerModel.materialize(
            Self.profile(
                id: "current", options: ["fast_mode": .bool(false)],
                featureValues: ["fast_mode": .bool(true)]))
        #expect(current.options == ["fast_mode": .bool(false)])
    }

    // MARK: Live agent apply

    @Test func agentApplyOmitsBlankFieldsAndEmptyOptions() {
        let resolved = AgentProfilesPickerModel.materialize(
            Self.profile(id: "p", model: "opus", thinkingOptionId: "  "))
        let apply = AgentProfilesPickerModel.agentApply(resolved, availableModeIds: ["plan"])
        #expect(apply?.modelId == "opus")
        #expect(apply?.modeId == nil)
        #expect(apply?.thinkingOptionId == nil)
        #expect(apply?.options.isEmpty == true)
    }

    @Test func agentApplyDropsAModeTheAgentDoesNotOffer() {
        let resolved = AgentProfilesPickerModel.materialize(
            Self.profile(id: "p", modeId: "yolo"))
        let offered = AgentProfilesPickerModel.agentApply(resolved, availableModeIds: ["plan"])
        #expect(offered?.modeId == nil)

        let kept = AgentProfilesPickerModel.agentApply(resolved, availableModeIds: ["yolo"])
        #expect(kept?.modeId == "yolo")
    }

    @Test func agentApplyDoesNothingWhileTheModeListIsUnknown() {
        let resolved = AgentProfilesPickerModel.materialize(
            Self.profile(id: "p", model: "opus"))
        #expect(AgentProfilesPickerModel.agentApply(resolved, availableModeIds: nil) == nil)
    }

    // MARK: Draft

    @Test func draftResolutionKeepsKnownChoices() {
        let resolved = AgentProfilesPickerModel.materialize(
            Self.profile(
                id: "p", model: "opus", modeId: "plan", thinkingOptionId: "high",
                options: ["fast_mode": .bool(true)]))
        let next = AgentProfilesPickerModel.draftResolution(
            resolved, provider: "claude", modelIds: ["opus", "sonnet"], defaultModelId: "sonnet",
            modeIds: ["plan", "default"], defaultModeId: "default", defaultThinkingId: "low")
        #expect(next.provider == "claude")
        #expect(next.modelId == "opus")
        #expect(next.modeId == "plan")
        #expect(next.thinkingOptionId == "high")
        #expect(next.options == ["fast_mode": .bool(true)])
    }

    @Test func draftResolutionFallsBackToProviderDefaults() {
        let resolved = AgentProfilesPickerModel.materialize(
            Self.profile(id: "p", model: "gone", modeId: "gone"))
        let next = AgentProfilesPickerModel.draftResolution(
            resolved, provider: "claude", modelIds: ["opus"], defaultModelId: "opus",
            modeIds: ["plan"], defaultModeId: "plan", defaultThinkingId: "low")
        #expect(next.modelId == "opus")
        #expect(next.modeId == "plan")
        #expect(next.thinkingOptionId == "low")
    }

    @Test func draftResolutionKeepsANamedThinkingLevelEvenWhenNotListed() {
        // Upstream's profile apply sends the stored level unchanged; the daemon decides.
        let resolved = AgentProfilesPickerModel.materialize(
            Self.profile(id: "p", thinkingOptionId: "stored"))
        let next = AgentProfilesPickerModel.draftResolution(
            resolved, provider: "claude", modelIds: ["opus"], defaultModelId: "opus",
            modeIds: [], defaultModeId: nil, defaultThinkingId: "low")
        #expect(next.thinkingOptionId == "stored")
    }

    @Test func draftResolutionWithNoModelUsesTheDefault() {
        let resolved = AgentProfilesPickerModel.materialize(Self.profile(id: "p"))
        let next = AgentProfilesPickerModel.draftResolution(
            resolved, provider: "claude", modelIds: ["opus"], defaultModelId: "opus",
            modeIds: ["plan"], defaultModeId: "plan", defaultThinkingId: "low")
        #expect(next.modelId == "opus")
        #expect(next.modeId == "plan")
    }

    // MARK: Picker search

    @Test func profileSearchMatchesTheNameAndModelInEitherOrder() {
        var release = Self.profile(id: "release", model: "ten-second-stream")
        release.name = "Release review"
        var uiWork = Self.profile(id: "ui-work", model: "one-minute-stream")
        uiWork.name = "UI work"

        #expect(
            ModelPickerSearch.rankedProfiles([release, uiWork], query: "ui work").map(\.id)
                == ["ui-work"])
        #expect(
            ModelPickerSearch.rankedProfiles([release, uiWork], query: "one minute").map(\.id)
                == ["ui-work"])
        #expect(
            ModelPickerSearch.rankedProfiles([release, uiWork], query: "release").map(\.id)
                == ["release"])
        #expect(ModelPickerSearch.rankedProfiles([release, uiWork], query: "missing").isEmpty)
        #expect(
            ModelPickerSearch.rankedProfiles([release, uiWork], query: "  ").map(\.id)
                == ["release", "ui-work"])
    }
}
#endif

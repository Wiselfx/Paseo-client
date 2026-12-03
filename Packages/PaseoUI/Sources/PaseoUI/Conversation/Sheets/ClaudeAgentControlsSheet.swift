#if canImport(UIKit)
import Foundation
import PaseoStore
import SwiftUI

/// ClaudeUI's picker chrome fed by the daemon's provider catalogue: model (with provider default),
/// thinking level, and the agent's mode. Every pick goes through `ConversationStore`.
struct ClaudeAgentControlsSheet: View {
    let session: HostSession
    let store: ConversationStore

    @Environment(\.dismiss) private var dismiss
    @State private var page: Page = .root
    /// Bumped by every pick, so the selection haptic is a sensory feedback of this view. The
    /// increment is synchronous, so it plays before the pick's `dismiss()`.
    @State private var pickPulse = 0
    /// The profile roster or editor presented over the picker.
    @State private var profileSheet: ProfilePickerSheet?
    /// Home's Profiles card. Seeded from the shared presentation rule below, so a running agent's
    /// sheet starts collapsed; the sheet owns the state so switching pages and coming back does
    /// not fold it, and reopening starts from the same rule again.
    @State private var profilesExpanded: Bool

    init(session: HostSession, store: ConversationStore) {
        self.session = session
        self.store = store
        let providerId: String?
        if let id = store.agent?.provider, !id.isEmpty {
            providerId = id
        } else {
            providerId = session.agentControl.readyProviders.first?.provider
        }
        let profiles =
            providerId.map {
                AgentProfilesPickerModel.applicable(
                    session.hostSettings.profiles, availableProviders: [$0])
            } ?? []
        _profilesExpanded = State(
            initialValue: AgentProfilesCard.presentation(
                isDraft: false, hasProfiles: !profiles.isEmpty,
                featureOn: session.hostSettings.supportsProfiles
            ).initiallyExpanded)
    }

    enum Page: Equatable { case root, models, thinking, modes, features, feature(String) }

    private var providerId: String? {
        if let id = store.agent?.provider, !id.isEmpty { return id }
        return session.agentControl.readyProviders.first?.provider
    }

    private var models: [AgentModelDefinition] {
        guard let providerId else { return [] }
        return session.agentControl.modelsShownFirst(forProvider: providerId)
    }

    /// The provider entry the daemon reported for this agent's provider, if the catalogue holds it.
    private var providerEntry: ProviderSnapshotEntry? {
        guard let providerId else { return nil }
        return session.agentControl.provider(providerId)
    }

    private var providerIsLoading: Bool { providerEntry?.status == .loading }

    /// A running agent is one provider's process, so only that provider's profiles can apply.
    private var profiles: [AgentProfile] {
        guard let providerId else { return [] }
        return AgentProfilesPickerModel.applicable(
            session.hostSettings.profiles, availableProviders: [providerId])
    }

    /// A host that cannot store profiles offers neither the roster nor a create row.
    private var canManageProfiles: Bool { session.hostSettings.supportsProfiles }

    private var editProfilesAction: (() -> Void)? {
        guard canManageProfiles else { return nil }
        return { profileSheet = .list }
    }

    private var createProfileAction: ((AgentProfileSeed) -> Void)? {
        guard canManageProfiles else { return nil }
        return { seed in profileSheet = .create(seed: seed, newId: UUID().uuidString) }
    }

    private var editProfileAction: ((AgentProfile) -> Void)? {
        guard canManageProfiles else { return nil }
        return { profile in profileSheet = .edit(profile) }
    }

    private var thinkingOptions: [ProviderThinkingOption] {
        guard let providerId, let modelId = store.agent?.model else { return [] }
        // The resolved level joins the list when the model does not report it, so the page shows
        // and checks it instead of falling back to the first option (upstream 08298dcc10).
        return ThinkingOptionResolution.thinkingOptions(
            session.agentControl.thinkingOptions(forProvider: providerId, modelId: modelId),
            including: effectiveThinkingId)
    }

    private var modes: [AgentMode] {
        if let modes = store.agent?.availableModes, !modes.isEmpty { return modes }
        guard let providerId else { return [] }
        return session.agentControl.modes(forProvider: providerId)
    }

    private var title: String {
        switch page {
        case .root: "Agent"
        case .models: "Model"
        case .thinking: "Thinking"
        case .modes: "Mode"
        case .features: "Features"
        case .feature: selectFeature?.label ?? "Feature"
        }
    }

    var body: some View {
        VStack(spacing: 18) {
            SheetHeader(
                title: title, back: page != .root,
                close: {
                    switch page {
                    case .root:
                        dismiss()
                    case .feature:
                        page = .features
                    default:
                        page = .root
                    }
                })
            content
            Spacer(minLength: 0)
        }
        .background(Palette.background)
        .foregroundStyle(Palette.ink)
        .paseoFeedback(.selection, trigger: pickPulse)
        // ⌘/ closes the picker while it is open (upstream's shared toggle:
        // `use-keyboard-toggle.ts`, `open && searchFocused => toggle`, and
        // `keyboard-shortcuts.test.ts:348`). The field that opened it is no longer first
        // responder once the sheet is up, so the sheet owns the second press.
        .background { dismissShortcut }
        // The root page scrolls, and `.large` is there for accessibility text sizes and short
        // windows where 430 pt cannot hold its rows.
        .presentationDetents([.height(430), .large])
        .presentationDragIndicator(.visible)
        .sheet(item: $profileSheet) { sheet in
            profileSheetBody(sheet)
        }
        .onAppear {
            let catalog = session.agentControl
            let providerMissing = store.agent.map { catalog.provider($0.provider) == nil } ?? true
            switch catalog.phase {
            case .idle, .failed:
                let cwd = store.agent?.cwd
                Task { await catalog.loadCatalog(cwd: cwd) }
            case .loading, .ready:
                // Another screen may have loaded a catalogue for a different workspace.
                if providerMissing {
                    let cwd = store.agent?.cwd
                    Task { await catalog.loadCatalog(cwd: cwd) }
                }
            }
        }
    }

    /// A zero-size button that only registers ⌘/. `dismiss()` is the full dismiss, so the chord
    /// toggles the picker closed from any page, as upstream's toggle does.
    private var dismissShortcut: some View {
        Button("Toggle model picker") { dismiss() }
            .keyboardShortcut("/", modifiers: .command)
            .frame(width: 0, height: 0)
            .opacity(0)
            .accessibilityHidden(true)
    }

    @ViewBuilder private var content: some View {
        switch session.agentControl.phase {
        case .loading where session.agentControl.providers.isEmpty:
            ProgressView().frame(maxWidth: .infinity).padding(.top, Space.xxl)
        case .failed(let message) where session.agentControl.providers.isEmpty:
            Text(message)
                .font(.paseo(.callout))
                .foregroundStyle(Palette.failureInk)
                .padding(.horizontal, Space.lg)
        default:
            switch page {
            case .root:
                ScrollView {
                    AgentControlsRootPage(
                        providerDetail: providerDetail,
                        modelValue: modelLabel(store.agent?.model),
                        thinkingValue: thinkingLabel,
                        modeValue: modeLabel,
                        featuresSummary: hasFeatures ? featuresSummary : nil,
                        onSelect: { page = $0 },
                        profiles: profiles, catalog: session.agentControl,
                        profilesFeatureOn: canManageProfiles,
                        profilesExpanded: $profilesExpanded,
                        onApplyProfile: { applyProfile($0) },
                        onEditProfiles: editProfilesAction)
                }
            case .models:
                AgentModelPage(
                    models: models, currentModelId: store.agent?.model,
                    isProviderLoading: providerIsLoading,
                    providerLabel: providerEntry?.label ?? providerId,
                    profiles: profiles, catalog: session.agentControl,
                    onPick: { pickModel($0) },
                    onApplyProfile: { applyProfile($0) },
                    onEditProfiles: editProfilesAction,
                    onCreateProfileFromModel: createProfileAction,
                    onEditProfileFromModel: editProfileAction)
            case .thinking:
                AgentThinkingPage(
                    options: thinkingOptions, effectiveId: effectiveThinkingId,
                    isProviderLoading: providerIsLoading, onChoose: { chooseThinking($0) })
            case .modes:
                AgentModePage(
                    modes: modes, currentModeId: store.agent?.currentModeId, onPick: { pickMode($0) })
            case .features:
                AgentFeaturesPage(
                    toggles: toggleableFeatures, selects: selectableFeatures,
                    onToggle: { setFeatureToggle($0, $1) },
                    onOpenSelect: { page = .feature($0) })
            case .feature:
                AgentFeatureSelectPage(select: selectFeature, onPick: { pickFeatureSelection($0, $1) })
            }
        }
    }

    private var agentFeatures: [AgentFeature] {
        store.agent?.features ?? []
    }

    /// The feature behind the current `.feature` page, or nil.
    private var selectFeature: AgentFeature.Select? {
        guard case .feature(let id) = page else { return nil }
        for feature in agentFeatures {
            if case .select(let select) = feature, select.id == id { return select }
        }
        return nil
    }

    private var toggleableFeatures: [AgentFeature.Toggle] {
        agentFeatures.compactMap { if case .toggle(let toggle) = $0 { return toggle } else { return nil } }
    }

    private var selectableFeatures: [AgentFeature.Select] {
        agentFeatures.compactMap { if case .select(let select) = $0 { return select } else { return nil } }
    }

    private var hasFeatures: Bool {
        !toggleableFeatures.isEmpty || !selectableFeatures.isEmpty
    }

    private var featuresSummary: String {
        let on = toggleableFeatures.count(where: \.value)
        return "\(on) on"
    }

    private var providerDetail: String? {
        guard let providerId else { return nil }
        let label = session.agentControl.provider(providerId)?.label ?? providerId
        return "Provider · \(label)"
    }

    private var effectiveThinkingId: String? {
        guard let agent = store.agent else { return nil }
        return agent.effectiveThinkingOptionId ?? agent.thinkingOptionId
    }

    private var thinkingLabel: String {
        guard let id = effectiveThinkingId else { return "Default" }
        return thinkingOptions.first(where: { $0.id == id })?.label ?? id
    }

    private var modeLabel: String {
        guard let id = store.agent?.currentModeId else { return "Default" }
        return modes.first(where: { $0.id == id })?.label ?? id
    }

    private func modelLabel(_ id: String?) -> String {
        guard let providerId else { return id ?? "Default" }
        if let id, let match = models.first(where: { $0.id == id }) { return match.label }
        return session.agentControl.defaultModel(forProvider: providerId)?.label ?? id ?? "Default"
    }

    private func pickModel(_ id: String) {
        pickPulse += 1
        Task {
            await store.setModel(id)
            dismiss()
        }
    }

    private func chooseThinking(_ id: String?) {
        pickPulse += 1
        Task {
            await store.setThinking(id)
            dismiss()
        }
    }

    private func pickMode(_ id: String) {
        pickPulse += 1
        Task {
            await store.setMode(id)
            dismiss()
        }
    }

    private func setFeatureToggle(_ featureId: String, _ value: Bool) {
        pickPulse += 1
        Task { await store.setFeatureToggle(featureId: featureId, value: value) }
    }

    private func pickFeatureSelection(_ featureId: String, _ value: String?) {
        pickPulse += 1
        page = .features
        Task { await store.setFeatureSelection(featureId: featureId, value: value) }
    }

    /// A profile writes its values into the running agent and is then forgotten: nothing stays
    /// bound to it, and the composer keeps naming the model. A mode the agent does not offer is
    /// dropped by `agentApply` rather than resetting the current one.
    private func applyProfile(_ profile: AgentProfile) {
        let resolved = AgentProfilesPickerModel.materialize(profile)
        guard
            let apply = AgentProfilesPickerModel.agentApply(
                resolved, availableModeIds: modes.map(\.id))
        else { return }
        pickPulse += 1
        Task {
            await store.applyProfile(
                modelId: apply.modelId, modeId: apply.modeId,
                thinkingOptionId: apply.thinkingOptionId, options: apply.options)
            dismiss()
        }
    }

    @ViewBuilder private func profileSheetBody(_ sheet: ProfilePickerSheet) -> some View {
        switch sheet {
        case .list:
            AgentProfilesPickerSheet(session: session)
        case .create(let seed, let newId):
            AgentProfileEditSheet(
                session: session,
                target: ProfileEditTarget(
                    mode: .create,
                    profile: AgentProfile(
                        id: newId, name: seed.name, provider: seed.provider,
                        model: seed.modelId)))
        case .edit(let profile):
            AgentProfileEditSheet(
                session: session, target: ProfileEditTarget(mode: .edit, profile: profile))
        }
    }
}
#endif

#if canImport(UIKit)
import Foundation
import PaseoStore
import SwiftUI

/// The draft's agent settings (UX-SPEC §3.1): provider, model, thinking and mode. The provider is
/// offered **only** before creation; once the session is bound to its harness the live agent's
/// sheet (`ClaudeAgentControlsSheet`) shows the model only, as upstream does.
///
/// Thinking is the same one-row-per-level list the live sheet uses (§4.2), never a slider.
///
/// Saved profiles are offered in the model page too: the draft form is the one surface that can
/// switch provider, so every profile the host can run is listed, and choosing one writes its
/// provider, model, mode, thinking and options into the draft.
struct DraftControlsSheet: View {
    let session: HostSession
    @Bindable var draft: DraftSession

    @Environment(\.dismiss) private var dismiss
    @State private var page: Page = .root
    /// Bumped by every pick; drives the selection haptic.
    @State private var selectionCount = 0
    /// The profile roster or editor presented over the picker.
    @State private var profileSheet: ProfilePickerSheet?
    /// Home's Profiles card. Seeded from the shared presentation rule: a new chat starts open.
    /// The draft sheet owns the state so switching pages and coming back does not fold it.
    @State private var profilesExpanded: Bool

    init(session: HostSession, draft: DraftSession) {
        self.session = session
        self.draft = draft
        // The catalogue can load after this sheet opens, so the seed reads the host's saved
        // profiles rather than the provider-filtered list the page computes. A profile that does
        // not apply to an enabled provider never shows the card, so the answer stays right.
        _profilesExpanded = State(
            initialValue: AgentProfilesCard.presentation(
                isDraft: true, hasProfiles: !session.hostSettings.profiles.isEmpty,
                featureOn: session.hostSettings.supportsProfiles
            ).initiallyExpanded)
    }

    enum Page: Equatable { case root, providers, models, thinking, modes }

    private var catalog: AgentControlStore { session.agentControl }

    private var providers: [ProviderSnapshotEntry] {
        catalog.providers.filter(\.enabled)
    }

    private var models: [AgentModelDefinition] {
        guard let providerId = draft.providerId else { return [] }
        return catalog.modelsShownFirst(forProvider: providerId)
    }

    private var thinkingOptions: [ProviderThinkingOption] {
        guard let providerId = draft.providerId, let modelId = draft.modelId else { return [] }
        return catalog.thinkingOptions(forProvider: providerId, modelId: modelId)
    }

    private var modes: [AgentMode] {
        guard let providerId = draft.providerId else { return [] }
        return catalog.modes(forProvider: providerId)
    }

    /// Every profile naming a provider this draft can start, one per id.
    private var profiles: [AgentProfile] {
        AgentProfilesPickerModel.applicable(
            session.hostSettings.profiles, availableProviders: providers.map(\.provider))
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

    private var title: String {
        switch page {
        case .root: "Agent"
        case .providers: "Provider"
        case .models: "Model"
        case .thinking: "Thinking"
        case .modes: "Mode"
        }
    }

    var body: some View {
        SheetScaffold(title, detents: .mediumLarge, onClose: { closePage() }) {
            VStack(spacing: 18) {
                switch page {
                case .root:
                    // Scrolls so the last rows stay reachable at large text sizes.
                    ScrollView {
                        VStack(spacing: Space.md) {
                            if AgentProfilesCard.presentation(
                                isDraft: true, hasProfiles: !profiles.isEmpty,
                                featureOn: canManageProfiles).visible {
                                AgentProfilesCard(
                                    profiles: profiles, catalog: catalog,
                                    expanded: $profilesExpanded,
                                    onApply: { applyProfile($0) },
                                    onEditProfiles: editProfilesAction)
                            }
                            RowGroup {
                                ListRow(title: "Provider", accessory: .value(providerLabel)) {
                                    page = .providers
                                }
                                RowDivider()
                                ListRow(title: "Model", accessory: .value(modelLabel)) { page = .models }
                                RowDivider()
                                ListRow(title: "Thinking", accessory: .value(thinkingLabel)) {
                                    page = .thinking
                                }
                                RowDivider()
                                ListRow(title: "Mode", accessory: .value(modeLabel)) { page = .modes }
                            }
                            .padding(.horizontal, Space.lg)
                        }
                    }
                case .providers:
                    DraftProviderPage(
                        providers: providers, selectedId: draft.providerId, phase: catalog.phase,
                        onSelect: { provider in
                            selectionCount += 1
                            draft.selectProvider(provider.provider, catalog: catalog)
                            page = .root
                        })
                case .models:
                    DraftModelPage(
                        models: models, selectedId: draft.modelId, isLoading: providerIsLoading,
                        providerLabel: draft.providerId.map { catalog.provider($0)?.label ?? $0 },
                        profiles: profiles, catalog: catalog,
                        onSelect: { id in
                            selectionCount += 1
                            draft.selectModel(id, catalog: catalog)
                            page = .root
                        },
                        onApplyProfile: { applyProfile($0) },
                        onEditProfiles: editProfilesAction,
                        onCreateProfileFromModel: createProfileAction,
                        onEditProfileFromModel: editProfileAction)
                case .thinking:
                    DraftThinkingPage(
                        options: thinkingOptions, selectedId: draft.thinkingOptionId,
                        isLoading: providerIsLoading,
                        onSelect: { id in
                            selectionCount += 1
                            draft.selectThinking(id)
                            page = .root
                        })
                case .modes:
                    DraftModePage(
                        modes: modes, selectedId: draft.modeId,
                        onSelect: { id in
                            selectionCount += 1
                            draft.selectMode(id)
                            page = .root
                        })
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(Palette.ink)
        }
        .paseoFeedback(.selection, trigger: selectionCount)
        .sheet(item: $profileSheet) { sheet in
            profileSheetBody(sheet)
        }
        // ⌘/ closes the draft's picker while it is open, the same toggle the conversation's
        // sheet gets (upstream `use-keyboard-toggle.ts`).
        .background { dismissShortcut }
        .task {
            // The draft's sheet can open before the conversation ever asked for a catalogue.
            if catalog.providers.isEmpty {
                let cwd = draft.cwd
                await catalog.loadCatalog(cwd: cwd.isEmpty ? nil : cwd)
            }
        }
    }

    /// A subpage's close control returns to the root page; only the root closes the sheet.
    private func closePage() {
        if page == .root {
            dismiss()
        } else {
            page = .root
        }
    }

    /// A zero-size button that only registers ⌘/, dismissing the picker as upstream's toggle does.
    private var dismissShortcut: some View {
        Button("Toggle model picker") { dismiss() }
            .keyboardShortcut("/", modifiers: .command)
            .frame(width: 0, height: 0)
            .opacity(0)
            .accessibilityHidden(true)
    }

    /// The chosen provider is still probing, so an empty model or thinking list may yet fill in.
    private var providerIsLoading: Bool {
        catalog.provider(draft.providerId ?? "")?.status == .loading
    }

    // MARK: Labels

    private var providerLabel: String {
        guard let providerId = draft.providerId else { return "Select" }
        return catalog.provider(providerId)?.label ?? providerId
    }

    private var modelLabel: String {
        guard let modelId = draft.modelId else { return "Select" }
        return models.first(where: { $0.id == modelId })?.label ?? modelId
    }

    private var thinkingLabel: String {
        guard let id = draft.thinkingOptionId else { return "Default" }
        return thinkingOptions.first(where: { $0.id == id })?.label ?? id
    }

    private var modeLabel: String {
        guard let id = draft.modeId else { return "Default" }
        return modes.first(where: { $0.id == id })?.label ?? id
    }

    // MARK: Profiles

    /// Applying a profile rewrites the draft's picks and is then forgotten; the composer keeps
    /// naming the model, never the profile. A model or mode the provider no longer offers falls
    /// back to its default, the profile's options become the draft's creation switches, and its
    /// system prompt rides the create request (upstream's `applyProfile` sets it on the form).
    private func applyProfile(_ profile: AgentProfile) {
        let resolved = AgentProfilesPickerModel.materialize(profile)
        let provider = resolved.provider
        let providerModels = catalog.models(forProvider: provider)
        let modelIds = providerModels.map(\.id)
        let defaultModelId = catalog.defaultModel(forProvider: provider)?.id
        let providerModes = catalog.modes(forProvider: provider)
        let modeIds = providerModes.map(\.id)
        let defaultModeId = catalog.provider(provider)?.defaultModeId ?? providerModes.first?.id
        let effectiveModelId = resolved.modelId.flatMap {
            modelIds.contains($0) ? $0 : nil
        } ?? defaultModelId
        let defaultThinkingId = effectiveModelId.flatMap { id in
            providerModels.first { $0.id == id }?.defaultThinkingOptionId
        }
        let resolution = AgentProfilesPickerModel.draftResolution(
            resolved, provider: provider, modelIds: modelIds, defaultModelId: defaultModelId,
            modeIds: modeIds, defaultModeId: defaultModeId,
            defaultThinkingId: defaultThinkingId)
        selectionCount += 1
        draft.selectProvider(provider, catalog: catalog)
        if let modelId = resolution.modelId, draft.modelId != modelId {
            draft.selectModel(modelId, catalog: catalog)
        }
        draft.selectThinking(resolution.thinkingOptionId)
        draft.selectMode(resolution.modeId)
        draft.applyProfileOptions(resolution.options)
        draft.applyProfileSystemPrompt(resolution.systemPrompt)
        dismiss()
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

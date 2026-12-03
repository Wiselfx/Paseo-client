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
    /// A failed pick is reported after the sheet closes, so the person never sees a closed sheet
    /// as success. The toast window sits above sheets.
    @Environment(\.toast) private var toast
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

    enum Page: Equatable { case root, providers, models, thinking, modes, features, feature(String) }

    /// The staged switch for this agent, when it changes the next send. Nil on a host without
    /// `features.providerSwitching` and when the draft names the live provider.
    private var stagedSwitch: StagedProviderSwitch? {
        store.providerSwitch.effective(for: agentId, liveProvider: store.agent?.provider)
    }

    private var isStaging: Bool { stagedSwitch != nil }

    /// The provider whose models/modes/thinking this picker is editing: the staged one while a
    /// switch is pending, otherwise the agent's live provider.
    private var providerId: String? {
        if let staged = stagedSwitch { return staged.provider }
        if let id = store.agent?.provider, !id.isEmpty { return id }
        return session.agentControl.readyProviders.first?.provider
    }

    private var agentId: String { store.agentId }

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
    /// While a switch is staged, live-agent profiles do not name the provider being edited.
    private var profiles: [AgentProfile] {
        guard !isStaging, let providerId else { return [] }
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

    /// A profile applies to the live agent, so it is unavailable while a switch is staged.
    private var applyProfileFromModelAction: ((AgentProfile) -> Void)? {
        guard !isStaging else { return nil }
        return { profile in applyProfile(profile) }
    }

    private var createProfileFromModelAction: ((AgentProfileSeed) -> Void)? {
        guard !isStaging else { return nil }
        return createProfileAction
    }

    private var editProfileAction: ((AgentProfile) -> Void)? {
        guard canManageProfiles else { return nil }
        return { profile in profileSheet = .edit(profile) }
    }

    private var thinkingOptions: [ProviderThinkingOption] {
        guard let providerId,
            let modelId = stagedSwitch?.model ?? store.agent?.model
        else { return [] }
        // The resolved level joins the list when the model does not report it, so the page shows
        // and checks it instead of falling back to the first option (upstream 08298dcc10).
        return ThinkingOptionResolution.thinkingOptions(
            session.agentControl.thinkingOptions(forProvider: providerId, modelId: modelId),
            including: effectiveThinkingId)
    }

    private var modes: [AgentMode] {
        // A staged switch edits the new provider's lists, not the live provider's snapshot.
        if isStaging {
            guard let providerId else { return [] }
            return session.agentControl.modes(forProvider: providerId)
        }
        if let modes = store.agent?.availableModes, !modes.isEmpty { return modes }
        guard let providerId else { return [] }
        return session.agentControl.modes(forProvider: providerId)
    }

    private var title: String {
        switch page {
        case .root: "Agent"
        case .providers: "Provider"
        case .models: "Model"
        case .thinking: "Thinking"
        case .modes: "Mode"
        case .features: "Features"
        case .feature: selectFeature?.label ?? "Feature"
        }
    }

    var body: some View {
        SheetScaffold(title, detents: .mediumLarge, onClose: { closePage() }) {
            VStack(spacing: 18) {
                content
                Spacer(minLength: 0)
            }
            .foregroundStyle(Palette.ink)
        }
        .paseoFeedback(.selection, trigger: pickPulse)
        // ⌘/ closes the picker while it is open (upstream's shared toggle:
        // `use-keyboard-toggle.ts`, `open && searchFocused => toggle`, and
        // `keyboard-shortcuts.test.ts:348`). The field that opened it is no longer first
        // responder once the sheet is up, so the sheet owns the second press.
        .background { dismissShortcut }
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

    /// A subpage's close control steps back one page; the root page closes the sheet.
    private func closePage() {
        switch page {
        case .root: dismiss()
        case .feature: page = .features
        default: page = .root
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
                        providerValue: providerLabel,
                        showsProvider: showsProviderRow,
                        modelValue: modelLabel(stagedSwitch?.model ?? store.agent?.model),
                        thinkingValue: thinkingLabel,
                        modeValue: modeLabel,
                        featuresSummary: (hasFeatures && !isStaging) ? featuresSummary : nil,
                        onSelect: { page = $0 },
                        profiles: profiles, catalog: session.agentControl,
                        profilesFeatureOn: canManageProfiles,
                        profilesExpanded: $profilesExpanded,
                        onApplyProfile: { applyProfile($0) },
                        onEditProfiles: editProfilesAction)
                }
            case .providers:
                VStack(spacing: Space.md) {
                    DraftProviderPage(
                        providers: session.agentControl.providers,
                        selectedId: providerId,
                        phase: session.agentControl.phase,
                        isEnabled: providerPickerEnabled,
                        onSelect: { pickProvider($0) })
                    if !providerPickerEnabled {
                        Text("The provider can change once this turn finishes.")
                            .font(.paseo(.footnote))
                            .foregroundStyle(Palette.secondaryInk)
                            .padding(.horizontal, Space.lg)
                    }
                }
            case .models:
                AgentModelPage(
                    models: models, currentModelId: stagedSwitch?.model ?? store.agent?.model,
                    isProviderLoading: providerIsLoading,
                    providerLabel: providerEntry?.label ?? providerId,
                    profiles: profiles, catalog: session.agentControl,
                    onPick: { pickModel($0) },
                    onApplyProfile: applyProfileFromModelAction,
                    onEditProfiles: editProfilesAction,
                    onCreateProfileFromModel: createProfileFromModelAction,
                    onEditProfileFromModel: editProfileAction)
            case .thinking:
                AgentThinkingPage(
                    options: thinkingOptions, effectiveId: effectiveThinkingId,
                    isProviderLoading: providerIsLoading, onChoose: { chooseThinking($0) })
            case .modes:
                AgentModePage(
                    modes: modes,
                    currentModeId: stagedSwitch?.modeId ?? store.agent?.currentModeId,
                    onPick: { pickMode($0) })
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
        if showsProviderRow {
            return session.agentControl.provider(providerId)?.description
        }
        // Without a Provider row the live provider stays named under Model, as before.
        let label = session.agentControl.provider(providerId)?.label ?? providerId
        return "Provider · \(label)"
    }

    /// The provider row exists only where the daemon supports switching; a 0.17.4 host shows the
    /// picker exactly as before.
    private var showsProviderRow: Bool { store.providerSwitch.isSupported }

    private var providerPickerEnabled: Bool {
        store.providerSwitch.isPickerEnabled(isRunning: store.isRunning)
    }

    private var providerLabel: String {
        guard let providerId else { return "Default" }
        return session.agentControl.provider(providerId)?.label ?? providerId
    }

    /// Picking the live provider clears a staged draft; picking another one stages it with the
    /// provider's default model, exactly as upstream's picker does.
    private func pickProvider(_ entry: ProviderSnapshotEntry) {
        guard providerPickerEnabled, entry.isAvailable else { return }
        pickPulse += 1
        if entry.provider == store.agent?.provider {
            store.providerSwitch.clear(for: agentId)
        } else {
            let model = session.agentControl.defaultModel(forProvider: entry.provider)?.id
            store.providerSwitch.stage(
                StagedProviderSwitch(provider: entry.provider, model: model), for: agentId)
        }
        dismiss()
    }

    private var effectiveThinkingId: String? {
        if let staged = stagedSwitch { return staged.thinkingOptionId ?? "default" }
        guard let agent = store.agent else { return nil }
        return agent.effectiveThinkingOptionId ?? agent.thinkingOptionId
    }

    private var thinkingLabel: String {
        if let staged = stagedSwitch {
            guard let id = staged.thinkingOptionId else { return "Default" }
            return thinkingOptions.first(where: { $0.id == id })?.label ?? id
        }
        guard let id = effectiveThinkingId else { return "Default" }
        return thinkingOptions.first(where: { $0.id == id })?.label ?? id
    }

    private var modeLabel: String {
        guard let id = stagedSwitch?.modeId ?? store.agent?.currentModeId else { return "Default" }
        return modes.first(where: { $0.id == id })?.label ?? id
    }

    private func modelLabel(_ id: String?) -> String {
        guard let providerId else { return id ?? "Default" }
        if let id, let match = models.first(where: { $0.id == id }) { return match.label }
        return session.agentControl.defaultModel(forProvider: providerId)?.label ?? id ?? "Default"
    }

    /// A pick dismisses on the tap, not on the round trip: the store applies the change
    /// optimistically and rolls it back if the daemon rejects it, so the closed sheet is never
    /// mistaken for success.
    private func pickModel(_ id: String) {
        pickPulse += 1
        if isStaging {
            // While staging, model/thinking edit the draft that the switch request will send.
            store.providerSwitch.patch(for: agentId) {
                $0.model = id
                $0.thinkingOptionId = nil
            }
            dismiss()
            return
        }
        dismiss()
        Task {
            let accepted = await store.setModel(id)
            if !accepted { reportFailure("Couldn't change the model.") }
        }
    }

    private func chooseThinking(_ id: String?) {
        pickPulse += 1
        if isStaging {
            store.providerSwitch.patch(for: agentId) { $0.thinkingOptionId = id }
            dismiss()
            return
        }
        dismiss()
        Task {
            let accepted = await store.setThinking(id)
            if !accepted { reportFailure("Couldn't change the thinking level.") }
        }
    }

    private func pickMode(_ id: String) {
        pickPulse += 1
        if isStaging {
            store.providerSwitch.patch(for: agentId) { $0.modeId = id }
            dismiss()
            return
        }
        dismiss()
        Task {
            let accepted = await store.setMode(id)
            if !accepted { reportFailure("Couldn't change the mode.") }
        }
    }

    private func setFeatureToggle(_ featureId: String, _ value: Bool) {
        pickPulse += 1
        Task {
            await store.setFeatureToggle(featureId: featureId, value: value)
            if let error = store.actionError { toast?.show(error, systemImage: "exclamationmark.triangle") }
        }
    }

    private func pickFeatureSelection(_ featureId: String, _ value: String?) {
        pickPulse += 1
        page = .features
        Task {
            await store.setFeatureSelection(featureId: featureId, value: value)
            if let error = store.actionError { toast?.show(error, systemImage: "exclamationmark.triangle") }
        }
    }

    /// A profile writes its values into the running agent and is then forgotten: nothing stays
    /// bound to it, and the composer keeps naming the model. Each field is applied optimistically
    /// in turn; the first rejection is reported after the sheet closes. A mode the agent does not
    /// offer is dropped by `agentApply` rather than resetting the current one.
    private func applyProfile(_ profile: AgentProfile) {
        let resolved = AgentProfilesPickerModel.materialize(profile)
        guard
            let apply = AgentProfilesPickerModel.agentApply(
                resolved, availableModeIds: modes.map(\.id))
        else { return }
        pickPulse += 1
        dismiss()
        Task {
            var failure: String?
            if let modelId = apply.modelId, !modelId.isEmpty {
                let accepted = await store.setModel(modelId)
                if !accepted { failure = failure ?? store.actionError }
            }
            if let modeId = apply.modeId, !modeId.isEmpty {
                let accepted = await store.setMode(modeId)
                if !accepted { failure = failure ?? store.actionError }
            }
            if let thinking = apply.thinkingOptionId, !thinking.isEmpty {
                let accepted = await store.setThinking(thinking)
                if !accepted { failure = failure ?? store.actionError }
            }
            if !apply.options.isEmpty {
                let offered = Set((store.agent?.features ?? []).map(\.id))
                for (key, value) in apply.options.sorted(by: { $0.key < $1.key })
                where offered.contains(key) {
                    await store.setFeature(featureId: key, value: value)
                    if let error = store.actionError { failure = failure ?? error }
                }
            }
            if let failure {
                toast?.show(failure, systemImage: "exclamationmark.triangle")
            }
        }
    }

    /// Reports a pick the daemon rejected (or the transport failed) from the store's own message.
    private func reportFailure(_ fallback: String) {
        toast?.show(store.actionError ?? fallback, systemImage: "exclamationmark.triangle")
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

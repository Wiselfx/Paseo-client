#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// The profile editor: icon, name, provider, model, mode, thinking, system prompt, notes and the
/// provider's feature switches. Seeded from an existing profile in edit mode; empty in create
/// mode. Saves by writing the whole list through `HostSettingsStore.mutateProfiles` (daemon config
/// `agentProfiles`), like upstream.
///
/// The system prompt is creation-only: clients apply it when starting a new agent from the
/// profile and omit it when applying the profile to a running agent.
struct AgentProfileEditSheet: View {
    let session: HostSession
    let target: ProfileEditTarget

    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var icon = ""
    @State private var providerID = ""
    @State private var model: String?
    @State private var modeId: String?
    @State private var thinkingOptionId: String?
    @State private var systemPrompt = ""
    @State private var notes = ""
    /// The provider's option values for this profile. Seeded from `options`, falling back to the
    /// older `featureValues`, and edited by the feature rows.
    @State private var options: [String: JSONValue] = [:]
    /// Option keys some feature answer ever drew as a control, and the keys the latest answer
    /// draws. A key in the first but not the second belongs to a model/mode that is no longer in
    /// use, so it is not saved (upstream `withoutLostControls`). A key no answer ever drew is a
    /// stored option with no control and always applies.
    @State private var drawnControlKeys: Set<String> = []
    @State private var answeredControlKeys: Set<String> = []
    @State private var features: [AgentFeature] = []
    @State private var featuresLoading = false
    @State private var featuresError: String?
    @State private var showIconPicker = false
    @State private var saving = false
    @State private var saveError: String?
    @State private var didSeed = false
    /// The values the sheet opened with, so it can tell an edit from a seed.
    @State private var seeded = Seeded(
        name: "", icon: "", providerID: "", model: nil, modeId: nil, thinkingOptionId: nil,
        systemPrompt: "", notes: "", options: [:])

    private struct Seeded: Equatable {
        var name: String
        var icon: String
        var providerID: String
        var model: String?
        var modeId: String?
        var thinkingOptionId: String?
        var systemPrompt: String
        var notes: String
        var options: [String: JSONValue]
    }

    private var entries: [ProviderSnapshotEntry] { session.agentControl.providers }
    private var providerOptions: [ProviderSnapshotEntry] {
        var options = entries
        if !providerID.isEmpty, !options.contains(where: { $0.provider == providerID }) {
            // Seeded from an existing profile whose provider is not in the current catalogue.
            options.append(ProviderSnapshotEntry(
                provider: providerID, status: .unknown(""), enabled: true, label: providerID))
        }
        return options
    }
    private var models: [AgentModelDefinition] {
        session.agentControl.models(forProvider: providerID)
    }
    private var modeOptions: [AgentMode] {
        session.agentControl.modes(forProvider: providerID)
    }
    private var effectiveModelID: String? {
        model ?? session.agentControl.defaultModel(forProvider: providerID)?.id
    }
    private var thinkingOptions: [ProviderThinkingOption] {
        guard let effectiveModelID else { return [] }
        return session.agentControl.thinkingOptions(
            forProvider: providerID, modelId: effectiveModelID)
    }

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canSave: Bool {
        !saving && !trimmedName.isEmpty && !providerID.isEmpty
    }
    private var catalogHint: String? {
        if entries.isEmpty {
            if case .failed(let message) = session.agentControl.phase {
                return "Could not load the provider catalogue: \(message)"
            }
            return "The provider catalogue is not loaded yet."
        }
        return nil
    }

    private var sheetTitle: String {
        target.mode == .create ? "New profile" : "Edit profile"
    }

    /// The sheet asks before throwing edits away.
    private var isDirty: Bool { didSeed && hasEdits }

    /// What the profile saves, and what the daemon resolves when re-listing features. An option a
    /// control used to draw but the latest answer no longer draws (the model changed to one that
    /// does not offer it) is dropped, so a later agent never receives an option its model ignores.
    /// Mirrors upstream `withoutLostControls` in `agent-controls/lost-controls.ts`.
    private var savedOptions: [String: JSONValue] {
        options.filter { key, _ in
            !drawnControlKeys.contains(key) || answeredControlKeys.contains(key)
        }
    }

    private var hasEdits: Bool {
        name != seeded.name || notes != seeded.notes || providerID != seeded.providerID
            || model != seeded.model || modeId != seeded.modeId
            || thinkingOptionId != seeded.thinkingOptionId || icon != seeded.icon
            || systemPrompt != seeded.systemPrompt || savedOptions != seeded.options
    }

    private var iconLabel: String { ProfileIcon.resolve(icon)?.label ?? "None" }

    private var toggles: [AgentFeature.Toggle] {
        features.compactMap { feature -> AgentFeature.Toggle? in
            guard case .toggle(let toggle) = feature else { return nil }
            return toggle
        }
    }

    private var selects: [AgentFeature.Select] {
        features.compactMap { feature -> AgentFeature.Select? in
            guard case .select(let select) = feature else { return nil }
            return select
        }
    }

    /// Re-lists the provider's features when the inputs that decide them change. The profile's
    /// own options ride along so the daemon resolves stored values.
    private var featureRequestKey: String {
        [providerID, effectiveModelID ?? "", modeId ?? "", thinkingOptionId ?? ""]
            .joined(separator: "|")
    }

    private var showFeatures: Bool {
        featuresLoading || !features.isEmpty || featuresError != nil
    }

    var body: some View {
        SheetScaffold(
            sheetTitle,
            detents: .large,
            confirm: SheetConfirm(
                "Save", isEnabled: canSave, isWorking: saving,
                identifier: "settings.profiles.save"
            ) {
                save()
            }
        ) {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.lg) {
                    // The save control is in the navigation bar, so a failure has to appear where
                    // the form starts, not at the end of a long scroll.
                    if let saveError {
                        InlineBanner(.failure, title: saveError)
                            .padding(.horizontal, Space.lg)
                    }
                    SettingsSectionLabel(title: "Name")
                    RowGroup {
                        nameField
                        RowDivider()
                        iconRow
                    }
                    SettingsSectionLabel(title: "Provider")
                    RowGroup {
                        ProfileOptionPicker(
                            title: "Provider",
                            current: providerID.isEmpty ? "Choose" : providerLabel(providerID),
                            selection: $providerID
                        ) {
                            if providerOptions.isEmpty {
                                Text("No providers reported")
                            } else {
                                ForEach(providerOptions) { option in
                                    Text(option.label ?? option.provider).tag(option.provider)
                                }
                            }
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("settings.profiles.provider")
                    }
                    SettingsSectionLabel(title: "Model")
                    RowGroup {
                        ProfileOptionPicker(
                            title: "Model",
                            current: modelLabel(model),
                            selection: $model
                        ) {
                            Text("Provider default").tag(String?.none)
                            ForEach(models) { option in
                                Text(option.label).tag(Optional(option.id))
                            }
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("settings.profiles.model")
                    }
                    SettingsSectionLabel(title: "Mode")
                    RowGroup {
                        ProfileOptionPicker(
                            title: "Mode",
                            current: modeLabel(modeId),
                            selection: $modeId
                        ) {
                            Text("Provider default").tag(String?.none)
                            ForEach(modeOptions, id: \.id) { option in
                                Text(option.label).tag(Optional(option.id))
                            }
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("settings.profiles.mode")
                    }
                    SettingsSectionLabel(title: "Thinking")
                    RowGroup {
                        ProfileOptionPicker(
                            title: "Thinking",
                            current: thinkingLabel(thinkingOptionId),
                            selection: $thinkingOptionId
                        ) {
                            Text("Provider default").tag(String?.none)
                            ForEach(thinkingOptions) { option in
                                Text(option.label).tag(Optional(option.id))
                            }
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("settings.profiles.thinking")
                    }
                    SettingsSectionLabel(title: "System prompt")
                    RowGroup { systemPromptField }
                    Text("Applies to new agents only.")
                        .font(.paseo(.footnote))
                        .foregroundStyle(Palette.secondaryInk)
                        .padding(.leading, Space.lg)
                    SettingsSectionLabel(title: "When to use")
                    RowGroup { notesField }
                    Text("Tells agents when to pick this profile.")
                        .font(.paseo(.footnote))
                        .foregroundStyle(Palette.secondaryInk)
                        .padding(.leading, Space.lg)
                    featuresSection
                    if let catalogHint {
                        Text(catalogHint)
                            .font(.paseo(.footnote))
                            .foregroundStyle(Palette.secondaryInk)
                            .padding(.leading, Space.lg)
                    }
                }
                .padding(.bottom, Space.xxl)
                .sheetDirty(isDirty)
            }
            .scrollIndicators(.hidden)
        }
        .onAppear(perform: seedIfNeeded)
        .task(id: featureRequestKey) { await loadFeatures() }
        .paseoFeedback(.selection, trigger: providerID) { old, _ in !old.isEmpty }
        .onChange(of: providerID) { old, _ in
            // A new provider has its own models, modes, thinking levels and features, so the old
            // picks go. The first value is the seed, not a choice.
            guard !old.isEmpty else { return }
            model = nil
            modeId = nil
            thinkingOptionId = nil
            options = [:]
            drawnControlKeys = []
            answeredControlKeys = []
        }
        .onChange(of: model) { old, new in
            reseedThinkingIfNeeded(from: old, to: new)
        }
        .sheet(isPresented: $showIconPicker) {
            ProfileIconPicker(selection: $icon)
        }
    }

    // MARK: Features

    @ViewBuilder private var featuresSection: some View {
        if showFeatures {
            SettingsSectionLabel(title: "Features")
            RowGroup {
                if features.isEmpty {
                    if featuresLoading {
                        HStack(spacing: Space.sm) {
                            ProgressView()
                                .controlSize(.small)
                            Text("Loading features…")
                                .font(.paseo(.callout))
                                .foregroundStyle(Palette.secondaryInk)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, Space.lg)
                        .frame(minHeight: 52)
                    } else if let featuresError {
                        Text(featuresError)
                            .font(.paseo(.footnote))
                            .foregroundStyle(Palette.failureInk)
                            .padding(.horizontal, Space.lg)
                            .padding(.vertical, Space.md)
                            .frame(minHeight: 52, alignment: .leading)
                    }
                } else {
                    // Rows stay while a new provider/model answer is in flight, dimmed and inert,
                    // so the section does not collapse to a spinner and jump the form.
                    Group {
                        ForEach(Array(toggles.enumerated()), id: \.element.id) { index, toggle in
                            FeatureToggleRow(toggle: toggle) { value in
                                setFeatureValue(toggle.id, .bool(value))
                            }
                            .accessibilityIdentifier("settings.profiles.feature.\(toggle.id)")
                            if index < toggles.count - 1 || !selects.isEmpty { RowDivider() }
                        }
                        ForEach(Array(selects.enumerated()), id: \.element.id) { index, select in
                            selectRow(select)
                            if index < selects.count - 1 { RowDivider() }
                        }
                    }
                    .disabled(featuresLoading)
                    .opacity(featuresLoading ? 0.6 : 1)
                }
            }
        }
    }

    private func selectRow(_ select: AgentFeature.Select) -> some View {
        ProfileOptionPicker(
            title: select.label,
            current: select.value.flatMap { value in
                select.options.first { $0.id == value }?.label
            } ?? "None",
            selection: Binding(
                get: { select.value },
                set: { newValue in
                    if let newValue {
                        setFeatureValue(select.id, .string(newValue))
                    } else {
                        clearFeatureValue(select.id)
                    }
                }
            )
        ) {
            Text("None").tag(String?.none)
            ForEach(select.options, id: \.id) { option in
                Text(option.label).tag(Optional(option.id))
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("settings.profiles.feature.\(select.id)")
    }

    /// Stores one feature value, both for the next save and for the row's immediate display.
    private func setFeatureValue(_ id: String, _ value: JSONValue) {
        options[id] = value
        features = features.map { feature in
            guard feature.id == id else { return feature }
            return feature.applying(value: value) ?? feature
        }
    }

    /// Drops an option's value; the daemon then falls back to the provider default.
    private func clearFeatureValue(_ id: String) {
        options[id] = nil
        features = features.map { feature in
            guard feature.id == id else { return feature }
            return feature.applying(value: .null) ?? feature
        }
    }

    @MainActor private func loadFeatures() async {
        guard !providerID.isEmpty else {
            features = []
            featuresLoading = false
            featuresError = nil
            return
        }
        featuresLoading = true
        featuresError = nil
        let result = await session.agentControl.providerFeatures(
            provider: providerID,
            model: effectiveModelID,
            modeId: modeId,
            thinkingOptionId: thinkingOptionId,
            options: savedOptions.isEmpty ? nil : savedOptions)
        guard !Task.isCancelled else { return }
        switch result {
        case .success(let list):
            let answered = Set(list.map(\.id).filter { !$0.isEmpty })
            answeredControlKeys = answered
            drawnControlKeys.formUnion(answered)
            features = list
            featuresError = nil
        case .failure(let message):
            features = []
            featuresError = message
        }
        featuresLoading = false
    }

    // MARK: Fields

    private var nameField: some View {
        TextField("Profile name", text: $name)
            .font(.paseo(.body))
            .padding(.horizontal, Space.lg)
            .frame(minHeight: 52)
            .textInputAutocapitalization(.words)
            .submitLabel(.done)
            .accessibilityIdentifier("settings.profiles.name.field")
    }

    private var iconRow: some View {
        Button {
            showIconPicker = true
        } label: {
            HStack(spacing: Space.md) {
                ProfileGlyph(
                    icon: icon.isEmpty ? nil : icon,
                    provider: providerID.isEmpty ? nil : providerID,
                    catalog: session.agentControl)
                Text("Icon")
                    .font(.paseo(.body))
                Spacer(minLength: Space.sm)
                Text(iconLabel)
                    .font(.paseo(.callout))
                    .foregroundStyle(Palette.secondaryInk)
                Image(systemName: "chevron.right")
                    .font(.glyph(.small, weight: .semibold))
                    .foregroundStyle(Palette.tertiaryInk)
            }
            .padding(.horizontal, Space.lg)
            .frame(minHeight: 52)
            .contentShape(.rect)
        }
        .buttonStyle(.paseoRow)
        .accessibilityLabel("Icon")
        .accessibilityValue(iconLabel)
        .accessibilityIdentifier("settings.profiles.icon")
    }

    private var systemPromptField: some View {
        TextField("Focus on layout, accessibility, and design tokens.", text: $systemPrompt, axis: .vertical)
            .font(.paseo(.callout))
            .lineLimit(3...6)
            .padding(.horizontal, Space.lg)
            .padding(.vertical, Space.md)
            .frame(minHeight: 52)
            .textInputAutocapitalization(.sentences)
            .accessibilityIdentifier("settings.profiles.systemPrompt.field")
    }

    private var notesField: some View {
        TextField("When to use this profile…", text: $notes, axis: .vertical)
            .font(.paseo(.callout))
            .lineLimit(2...5)
            .padding(.horizontal, Space.lg)
            .padding(.vertical, Space.md)
            .frame(minHeight: 52)
            .accessibilityIdentifier("settings.profiles.notes.field")
    }

    // MARK: Labels

    private func providerLabel(_ id: String) -> String {
        entries.first { $0.provider == id }?.label ?? id
    }

    private func modelLabel(_ id: String?) -> String {
        guard let id else { return "Provider default" }
        return models.first { $0.id == id }?.label ?? id
    }

    private func modeLabel(_ id: String?) -> String {
        guard let id else { return "Provider default" }
        return modeOptions.first { $0.id == id }?.label ?? id
    }

    private func thinkingLabel(_ id: String?) -> String {
        guard let id else { return "Provider default" }
        return thinkingOptions.first { $0.id == id }?.label ?? id
    }

    // MARK: Lifecycle

    private func seedIfNeeded() {
        guard !didSeed else { return }
        didSeed = true
        let seed = target.profile
        name = seed?.name ?? ""
        icon = seed?.icon ?? ""
        providerID = seed?.provider ?? defaultProvider
        model = seed?.model
        modeId = seed?.modeId
        thinkingOptionId = seed?.thinkingOptionId
        systemPrompt = seed?.systemPrompt ?? ""
        notes = seed?.notes ?? ""
        options = seed.map { AgentProfileSummary.options($0) } ?? [:]
        seeded = Seeded(
            name: name, icon: icon, providerID: providerID, model: model, modeId: modeId,
            thinkingOptionId: thinkingOptionId, systemPrompt: systemPrompt, notes: notes,
            options: options)
        // A profile is host-wide, so reload the global catalogue even when the composer last
        // loaded a workspace-scoped one. A stored profile keeps its own provider/model ids; a
        // create-mode default that the global catalogue does not know falls back to its first
        // ready provider.
        guard session.agentControl.phase == .idle
            || session.agentControl.catalogScopeCwd != nil
        else { return }
        Task {
            await session.agentControl.loadCatalog(cwd: nil)
            if target.profile == nil, session.agentControl.provider(providerID) == nil {
                providerID = defaultProvider
            }
        }
    }

    private var defaultProvider: String {
        entries.first { $0.status == .ready }?.provider ?? entries.first?.provider ?? ""
    }

    /// Thinking options belong to a model, so a level the newly chosen model does not offer has
    /// to go; upstream reseeds it to that model's default (`setModel` in
    /// `profile-form-model.ts`). The seed is skipped: a stored profile may name a model the
    /// catalogue does not know yet, and an unknown catalogue must never clear a stored level.
    private func reseedThinkingIfNeeded(from oldModel: String?, to newModel: String?) {
        guard oldModel != nil, let newModel,
            models.contains(where: { $0.id == newModel })
        else { return }
        let available = session.agentControl.thinkingOptions(
            forProvider: providerID, modelId: newModel)
        if let thinkingOptionId, available.contains(where: { $0.id == thinkingOptionId }) {
            return
        }
        thinkingOptionId = defaultThinkingOption(forModel: newModel)
    }

    private func defaultThinkingOption(forModel modelId: String) -> String? {
        if let declared = models.first(where: { $0.id == modelId })?.defaultThinkingOptionId,
            !declared.isEmpty
        {
            return declared
        }
        let options = session.agentControl.thinkingOptions(
            forProvider: providerID, modelId: modelId)
        return options.first { $0.isDefault == true }?.id ?? options.first?.id
    }

    // MARK: Save

    private func save() {
        let trimmed = trimmedName
        guard !trimmed.isEmpty, !providerID.isEmpty else { return }
        saving = true
        saveError = nil
        var profile = target.profile
            ?? AgentProfile(id: UUID().uuidString, name: trimmed, provider: providerID)
        profile.name = trimmed
        profile.icon = icon.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : icon
        profile.provider = providerID
        profile.model = model
        profile.modeId = modeId
        profile.thinkingOptionId = thinkingOptionId
        let trimmedPrompt = systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        // Always sent, empty included: the daemon treats an omitted `systemPrompt` as a write
        // from an older app and preserves the stored prompt; `""` explicitly clears it.
        profile.systemPrompt = trimmedPrompt
        profile.notes = notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : notes.trimmingCharacters(in: .whitespacesAndNewlines)
        // Always sent, empty included: the daemon reads a write without `options` as one from
        // an app that predates them and keeps the profile's stored options. Options a model no
        // longer draws are dropped here. The legacy `featureValues` key is retired; its values
        // were folded into `options` at seed.
        profile.options = savedOptions
        profile.featureValues = nil
        Task {
            // Serialized with roster writes, so an in-flight move/duplicate cannot be clobbered
            // by this save or vice versa.
            let ok = await session.hostSettings.mutateProfiles { current in
                if target.mode == .edit,
                    let existing = current.firstIndex(where: { $0.id == profile.id })
                {
                    current[existing] = profile
                } else {
                    current.append(profile)
                }
            }
            saving = false
            if ok {
                Haptics.success()
                dismiss()
            } else {
                saveError = session.hostSettings.error ?? "The host rejected that profile."
                Haptics.failure()
            }
        }
    }
}
#endif

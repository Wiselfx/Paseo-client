#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// The schedule editor, presented as a sheet from the list or the detail page. `SheetScaffold`
/// owns the title, Close and Save; `.sheetDirty` blocks the swipe-down and makes Close ask
/// "Discard changes?" when something changed, so an unsaved draft is never lost. The keyboard has
/// a Done button for the number pad and the prompt editor.
struct ScheduleEditorPage: View {
    let session: HostSession
    let seed: ClaudeSchedulesView.EditorSeed

    @Environment(\.dismiss) private var dismiss
    @Environment(\.toast) private var toast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The picker this editor pushes; nil shows the form.
    enum Picker: Hashable {
        case provider, model, mode, thinking
    }

    @State private var picker: Picker?
    @State private var isSaving = false

    /// The editable values, and what they were when the page opened. Both are `@State`, so a
    /// re-init of the page (the stores may have loaded since) never moves the baseline.
    @State private var fields: ScheduleEditorFields
    @State private var baseline: ScheduleEditorFields
    @State private var usePreset: Int?
    /// A cadence that is `.every` or otherwise not one we can edit as cron: shown read-only.
    @State private var readOnlyCadence: String?

    @FocusState private var promptFocused: Bool
    @FocusState private var maxRunsFocused: Bool

    private var schedules: SchedulesStore { session.schedules }
    var workspaces: [WorkspaceDescriptor] {
        session.workspaceDirectory.groups.flatMap(\.workspaces)
    }
    private var isHeartbeat: Bool { seed.isHeartbeat }
    /// Upstream hides archive-on-finish and isolation (and omits both from payloads) on hosts
    /// without workspace multiplicity: an old daemon ignores the fields, so the controls would
    /// lie.
    private var supportsWorkspaceOptions: Bool {
        session.workspaceDirectory.supportsWorkspaceCreate
    }
    /// Isolation applies only to a git project on a host that can create worktrees. The project
    /// list resolves a target whose workspaces are all archived, which the open workspace list
    /// alone would miss.
    private var canUseWorktreeIsolation: Bool {
        ScheduleIsolationPolicy.canUseWorktree(
            cwd: fields.cwd, workspaces: workspaces,
            projects: session.workspaceDirectory.projects,
            supportsWorkspaceOptions: supportsWorkspaceOptions)
    }
    /// What the payload carries. A stored worktree choice is kept until the directory is known,
    /// so a save during the first load does not downgrade it; once the directory is known and
    /// the selected directory is not a git project, it reads as local, as upstream does.
    private var effectiveIsolation: ScheduleIsolation {
        ScheduleIsolationPolicy.effective(
            stored: fields.isolation, canUseWorktree: canUseWorktreeIsolation,
            hasLoaded: session.workspaceDirectory.hasLoaded)
    }
    var catalog: AgentControlStore { session.agentControl }

    init(session: HostSession, seed: ClaudeSchedulesView.EditorSeed) {
        self.session = session
        self.seed = seed
        let initial = ScheduleEditorFields(
            seed: seed,
            defaultCwd: session.workspaceDirectory.groups.first?.workspaces.first?.cwd ?? "",
            defaultProviderId: session.agentControl.readyProviders.first?.provider ?? "")
        _fields = State(initialValue: initial)
        _baseline = State(initialValue: initial)
        _usePreset = State(
            initialValue: CadencePreset.all.firstIndex(where: { $0.expression == initial.cron }))
        var readOnly: String?
        if let cadence = seed.stored?.summary.cadence {
            switch cadence {
            case .cron: break
            default: readOnly = cadence.words()
            }
        }
        _readOnlyCadence = State(initialValue: readOnly)
    }

    var body: some View {
        SheetScaffold(
            seed.title,
            detents: .large,
            confirm: SheetConfirm(
                "Save", isEnabled: canSave, isWorking: isSaving,
                identifier: "schedule.save"
            ) {
                save()
            }
        ) {
            PageList {
                Section {
                    TextField("Name", text: $fields.name, prompt: Text("Optional"))
                        .font(.paseo(.callout))
                        .textInputAutocapitalization(.sentences)
                        .padding(.horizontal, Space.lg)
                        .frame(minHeight: 44)
                        .panelRow()
                        .accessibilityIdentifier("schedule.name")
                } header: {
                    Text("Name")
                }
                Section {
                    SchedulePromptField(prompt: $fields.prompt, isFocused: $promptFocused)
                        .panelRow()
                } header: {
                    Text("Prompt")
                }
                Section {
                    ScheduleCadenceSection(
                        cron: $fields.cron, timezone: $fields.timezone, usePreset: $usePreset,
                        readOnlyCadence: readOnlyCadence, cronIsInvalid: fields.cronIsInvalid)
                } header: {
                    Text("Cadence")
                }
                Section {
                    TextField("Max runs", text: $fields.maxRunsText, prompt: Text("Unlimited"))
                        .keyboardType(.numberPad)
                        .focused($maxRunsFocused)
                        .font(.paseo(.callout))
                        .padding(.horizontal, Space.lg)
                        .frame(minHeight: 44)
                        .panelRow()
                        .accessibilityIdentifier("schedule.maxRuns")
                } header: {
                    Text("Max runs")
                } footer: {
                    if fields.maxRunsIsInvalid {
                        Text("Use a whole number of 1 or more, or leave empty for unlimited.")
                            .font(.paseo(.footnote))
                            .foregroundStyle(Palette.failureInk)
                    }
                }
                if isHeartbeat {
                    Section {
                        Text("This schedule prompts an existing agent every run.")
                            .font(.paseo(.caption))
                            .foregroundStyle(Palette.secondaryInk)
                            .padding(.horizontal, Space.lg)
                            .panelRow(Palette.background)
                    }
                } else {
                    Section {
                        ScheduleWorkspaceRows(workspaces: workspaces, cwd: $fields.cwd)
                    } header: {
                        Text("Target workspace")
                    }
                    Section {
                        ScheduleAgentRows(
                            providerValue: providerValue, modelValue: modelValue,
                            modeValue: modeValue, thinkingValue: thinkingValue, picker: $picker)
                    } header: {
                        Text("Agent")
                    }
                    if canUseWorktreeIsolation, !fields.cwd.isEmpty {
                        Section {
                            ScheduleIsolationRows(isolation: $fields.isolation)
                        } header: {
                            Text("Isolation")
                        }
                    }
                    if supportsWorkspaceOptions, !fields.cwd.isEmpty {
                        Section {
                            Toggle(isOn: $fields.archiveOnFinish) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Archive on finish")
                                        .font(.paseo(.body))
                                        .foregroundStyle(Palette.ink)
                                    Text("Archive this run's workspace when it finishes.")
                                        .font(.paseo(.footnote))
                                        .foregroundStyle(Palette.secondaryInk)
                                }
                            }
                            .tint(Palette.toggleTint)
                            .padding(.horizontal, Space.lg)
                            .padding(.vertical, Space.md)
                            .frame(minHeight: 44)
                            .panelRow()
                            .accessibilityIdentifier("schedule.archiveOnFinish")
                        } header: {
                            Text("Run")
                        }
                    }
                }
                if let actionError = schedules.actionError {
                    Section {
                        InlineBanner(.failure, title: actionError)
                            .panelRow(Palette.background)
                    }
                }
            }
            .sheetDirty(isDirty)
            .animation(
                Motion.disclosure.resolved(reduceMotion: reduceMotion), value: fields.cwd.isEmpty)
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") {
                        promptFocused = false
                        maxRunsFocused = false
                    }
                }
            }
            .navigationDestination(item: $picker) { which in
                pickerPage(which)
            }
            // The pickers offer what the schedule's target workspace can run, not whatever scope
            // the composer loaded last. Upstream keys the snapshot by the form's cwd and re-applies
            // it when the directory changes.
            .task(id: fields.cwd) {
                let scope = fields.cwd.trimmingCharacters(in: .whitespacesAndNewlines)
                if scope.isEmpty {
                    if catalog.phase == .idle { await catalog.loadCatalog(cwd: nil) }
                } else if catalog.catalogScopeCwd != scope {
                    await catalog.loadCatalog(cwd: scope)
                }
            }
        }
    }

    // MARK: Picker

    @ViewBuilder private func pickerPage(_ which: Picker) -> some View {
        switch which {
        case .provider:
            SchedulePickerPage(
                title: "Provider", rows: providerPickerRows, selected: $fields.providerId
            ) {
                fields.modelId = ""
                fields.modeId = ""
                fields.thinkingId = ""
            }
        case .model:
            SchedulePickerPage(title: "Model", rows: modelPickerRows, selected: $fields.modelId) {
                fields.thinkingId = ""
            }
        case .mode:
            SchedulePickerPage(title: "Mode", rows: modePickerRows, selected: $fields.modeId)
        case .thinking:
            SchedulePickerPage(title: "Thinking", rows: thinkingPickerRows, selected: $fields.thinkingId)
        }
    }

    private var providerPickerRows: [SchedulePickerRow] {
        guard !catalog.readyProviders.isEmpty else {
            return []
        }
        return catalog.readyProviders.map { entry in
            SchedulePickerRow(
                id: entry.provider,
                title: entry.label ?? entry.provider,
                detail: entry.description,
                badge: nil)
        }
    }

    private var modelPickerRows: [SchedulePickerRow] {
        let models = catalog.models(forProvider: fields.providerId)
        return [
            SchedulePickerRow(
                id: "", title: "Provider default", detail: nil, badge: nil)
        ] + models.map { model in
            SchedulePickerRow(
                id: model.id,
                title: model.label,
                detail: model.description,
                badge: model.isDefault == true ? "Default" : nil)
        }
    }

    private var modePickerRows: [SchedulePickerRow] {
        let modes = catalog.modes(forProvider: fields.providerId)
        return [
            SchedulePickerRow(id: "", title: "Provider default", detail: nil, badge: nil)
        ] + modes.map { mode in
            SchedulePickerRow(
                id: mode.id, title: mode.label, detail: mode.description, badge: nil)
        }
    }

    private var thinkingPickerRows: [SchedulePickerRow] {
        guard let modelId = resolvedThinkingModelId else {
            return [
                SchedulePickerRow(id: "", title: "Provider default", detail: nil, badge: nil)
            ]
        }
        let options = catalog.thinkingOptions(forProvider: fields.providerId, modelId: modelId)
        return [
            SchedulePickerRow(id: "", title: "Provider default", detail: nil, badge: nil)
        ] + options.map { option in
            SchedulePickerRow(
                id: option.id,
                title: option.label,
                detail: option.description,
                badge: option.isDefault == true ? "Default" : nil)
        }
    }

    // MARK: Values

    private var providerValue: String {
        if fields.providerId.isEmpty { return "Choose a provider" }
        return catalog.provider(fields.providerId)?.label ?? fields.providerId
    }

    private var modelValue: String {
        if fields.modelId.isEmpty { return "Provider default" }
        if let match = catalog.models(forProvider: fields.providerId).first(where: { $0.id == fields.modelId }) {
            return match.label
        }
        return fields.modelId
    }

    private var modeValue: String {
        if fields.modeId.isEmpty { return "Provider default" }
        return catalog.modes(forProvider: fields.providerId).first(where: { $0.id == fields.modeId })?.label
            ?? fields.modeId
    }

    private var thinkingValue: String {
        if fields.thinkingId.isEmpty { return "Provider default" }
        guard let modelId = resolvedThinkingModelId else { return fields.thinkingId }
        return catalog.thinkingOptions(forProvider: fields.providerId, modelId: modelId)
            .first(where: { $0.id == fields.thinkingId })?.label ?? fields.thinkingId
    }

    var resolvedThinkingModelId: String? {
        if !fields.modelId.isEmpty { return fields.modelId }
        return catalog.defaultModel(forProvider: fields.providerId)?.id
    }

    // MARK: Validation

    private var canSave: Bool {
        fields.canSave(isHeartbeat: isHeartbeat, hasReadOnlyCadence: readOnlyCadence != nil)
    }

    /// True once any field differs from what the editor opened with (PLAN §RI 11).
    private var isDirty: Bool { fields != baseline }

    // MARK: Save

    private func save() {
        isSaving = true
        if let stored = seed.stored {
            Task {
                let edits = fields.edits(
                    for: stored, hasReadOnlyCadence: readOnlyCadence != nil,
                    supportsWorkspaceOptions: supportsWorkspaceOptions,
                    isolation: effectiveIsolation)
                if await schedules.update(stored.id, edits) {
                    toast?.show("Saved")
                    isSaving = false
                    Haptics.success()
                    dismiss()
                    return
                }
                isSaving = false
            }
        } else {
            Task {
                let created = await schedules.create(
                    fields.draft(
                        supportsWorkspaceOptions: supportsWorkspaceOptions,
                        isolation: effectiveIsolation))
                if created != nil {
                    toast?.show("Schedule created")
                    isSaving = false
                    Haptics.success()
                    dismiss()
                    return
                }
                isSaving = false
            }
        }
    }
}
#endif

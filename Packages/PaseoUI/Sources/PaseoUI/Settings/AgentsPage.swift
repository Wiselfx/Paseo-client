#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// Settings → Host → Agents: the Paseo tools switches, the system prompt appended to every
/// agent, orchestration skills, restart recovery, idle cleanup and the host's agent profiles.
struct AgentsPage: View {
    let session: HostSession

    @State private var appendPromptDraft: String?
    @State private var appendPromptSaving = false
    @State private var showResumePromptSheet = false
    /// Optimistic tool switches: they flip at once and fall back to the host's config when the
    /// save finishes (successfully or not).
    @State private var optimisticToolsEnabled: Bool?
    @State private var optimisticToolGroups: [AgentToolGroup: Bool] = [:]
    /// The last save that started for each control. A finishing save clears the optimistic value
    /// only when it is still the newest one; an earlier save must not undo a later tap.
    @State private var masterToolsSaveGeneration = 0
    @State private var groupToolsSaveGenerations: [AgentToolGroup: Int] = [:]
    /// Optimistic values for the two config rows that are not plain `ListRow`s (they carry an
    /// info tip and, for restart recovery, an Edit button). Same rule as `OptimisticToggleRow`:
    /// the host value is the base, a tap shows at once, and a rejected save reverts.
    @State private var pendingResumeOnStartup: Bool?
    @State private var pendingIdleCleanup: Bool?
    @State private var resumeTick = 0
    @State private var resumeFailureTick = 0
    @State private var idleTick = 0
    @State private var idleFailureTick = 0
    @FocusState private var appendPromptFocused: Bool

    private var hostSettings: HostSettingsStore { session.hostSettings }
    private var agentSkills: AgentSkillsStore { session.agentSkills }

    var body: some View {
        PageList {
            Section {
                toolsMasterRow
                if hostSettings.supportsDaemonToolsConfig {
                    if agentTools.enabled {
                        ForEach(AgentToolGroup.allCases, id: \.self) { group in
                            toolsGroupRow(group)
                        }
                    }
                } else {
                    // COMPAT(daemonToolsConfig): an old host exposes only the browser switch.
                    legacyBrowserToolsRow
                }
            } header: {
                Text("Tools")
            } footer: {
                if hostSettings.supportsDaemonToolsConfig {
                    Text("Tools added by plugins also follow Enable tools.")
                } else {
                    Text("Update this host to configure individual tool groups.")
                }
            }
            Section {
                SystemPromptCard(
                    title: "Appended to every agent's system prompt",
                    placeholder: "What every agent should always know…",
                    draft: appendPromptBinding,
                    focused: $appendPromptFocused,
                    saving: appendPromptSaving,
                    dirty: appendPromptDirty
                ) {
                    saveAppendPrompt()
                }
                .panelRow()
            } header: {
                Text("System prompt")
            }
            Section {
                if !isConnected {
                    ListRow(
                        title: "Paseo skills",
                        subtitle: "Connect to this host to manage orchestration skills.")
                        .panelRow()
                } else if agentSkills.supportsSkillManagement {
                    AgentSkillsRow(skills: agentSkills)
                        .panelRow()
                } else {
                    ListRow(
                        title: "Paseo skills",
                        subtitle: "Update this host to manage orchestration skills."
                    )
                    .panelRow()
                }
            } header: {
                Text("Skills")
            }
            // COMPAT(restartRecovery): the card needs the host's `resumeOnStartupSetting`
            // feature (messages.ts:240-271, daemon v0.14.0); an old host drops the patch.
            if hostSettings.supportsResumeOnStartup {
                Section {
                    ResumeOnStartupRow(
                        isOn: resumeOnStartupBinding,
                        canEdit: resumeOnStartupEnabled,
                        isDisabled: configControlsDisabled,
                        onEdit: { showResumePromptSheet = true }
                    )
                    .panelRow()
                    .paseoFeedback(.selection, trigger: resumeTick)
                    .paseoFeedback(.failure, trigger: resumeFailureTick)
                } header: {
                    Text("Restart recovery")
                }
            }
            // COMPAT(idleRuntimeCleanup): `idleRuntimeCleanupSetting`, daemon v0.13.0.
            if hostSettings.supportsIdleRuntimeCleanup {
                Section {
                    SettingsToggleRow(
                        title: "Release idle agents",
                        hint: "Free up memory after an hour of inactivity.",
                        info:
                            "Stops the agent's process while keeping its conversation. Send a message to resume.\n\nActive work, pending notifications, and provider safety checks prevent cleanup.",
                        isOn: idleCleanupBinding,
                        isDisabled: configControlsDisabled
                    )
                    .panelRow()
                    .paseoFeedback(.selection, trigger: idleTick)
                    .paseoFeedback(.failure, trigger: idleFailureTick)
                } header: {
                    Text("Idle agents")
                }
            }
            Section {
                VStack(alignment: .leading, spacing: Space.sm) {
                    AgentProfilesSection(session: session)
                }
                .panelRow(Palette.background)
            }
            if let error = agentSkills.error {
                Section {
                    InlineBanner(
                        .failure, title: error,
                        action: ("Try again", { Task { await agentSkills.load() } }))
                        .panelRow(Palette.background)
                }
            }
            if let error = hostSettings.error {
                Section {
                    InlineBanner(
                        .failure, title: error,
                        action: ("Try again", { Task { await hostSettings.load() } }))
                        .panelRow(Palette.background)
                }
            }
        }
        .inlinePageTitle("Agents")
        .refreshable {
            await hostSettings.load()
            await agentSkills.load()
        }
        .sheet(isPresented: $showResumePromptSheet) { ResumePromptSheet(hostSettings: hostSettings) }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") {
                    if appendPromptFocused, appendPromptDirty { saveAppendPrompt() }
                    appendPromptFocused = false
                }
            }
        }
    }

    // MARK: Shared save helpers

    private var isConnected: Bool {
        if case .connected = session.connection { return true }
        return false
    }

    /// Only an unloaded config disables a switch; a save in flight must not dim the page.
    private var configControlsDisabled: Bool {
        hostSettings.config == nil
    }

    private var resumeOnStartupBinding: Binding<Bool> {
        Binding(
            get: { pendingResumeOnStartup ?? (hostSettings.config?.resumeOnStartup == true) },
            set: { setResumeOnStartup($0) })
    }

    private func setResumeOnStartup(_ enabled: Bool) {
        guard hostSettings.config != nil, pendingResumeOnStartup == nil else { return }
        pendingResumeOnStartup = enabled
        resumeTick += 1
        var patch = DaemonConfigPatch()
        patch.resumeOnStartup = enabled
        Task {
            let saved = await hostSettings.save(patch)
            pendingResumeOnStartup = nil
            if !saved { resumeFailureTick += 1 }
        }
    }

    private var idleCleanupBinding: Binding<Bool> {
        Binding(
            get: { pendingIdleCleanup ?? (hostSettings.config?.idleRuntimeCleanup != false) },
            set: { setIdleCleanup($0) })
    }

    private func setIdleCleanup(_ enabled: Bool) {
        guard hostSettings.config != nil, pendingIdleCleanup == nil else { return }
        pendingIdleCleanup = enabled
        idleTick += 1
        var patch = DaemonConfigPatch()
        patch.idleRuntimeCleanup = enabled
        Task {
            let saved = await hostSettings.save(patch)
            pendingIdleCleanup = nil
            if !saved { idleFailureTick += 1 }
        }
    }

    // MARK: Tools (upstream 95cc11ab7b)

    private var agentTools: AgentToolsState {
        AgentToolsConfig.resolve(
            config: hostSettings.config,
            supportsToolsConfig: hostSettings.supportsDaemonToolsConfig)
    }

    private var toolsMasterRow: some View {
        ListRow(
            title: "Enable tools",
            subtitle: "Let Paseo and plugins give tools to agents",
            accessory: ListRow.Accessory.toggle(toolsEnabledBinding))
            .panelRow()
            .disabled(configControlsDisabled)
            .accessibilityIdentifier("settings.config.Enable tools")
    }

    private func toolsGroupRow(_ group: AgentToolGroup) -> some View {
        let on = agentTools.enabled
        return ListRow(
            title: group.title,
            subtitle: group.hint,
            accessory: ListRow.Accessory.toggle(groupBinding(group)))
            .panelRow()
            .disabled(configControlsDisabled || !on)
            .opacity(on ? 1 : 0.5)
            .accessibilityIdentifier("settings.config.Tools.\(group.rawValue)")
    }

    private var legacyBrowserToolsRow: some View {
        ListRow(
            title: AgentToolGroup.browser.title,
            subtitle: AgentToolGroup.browser.hint,
            accessory: ListRow.Accessory.toggle(groupBinding(.browser)))
            .panelRow()
            .disabled(configControlsDisabled || !agentTools.enabled)
            .accessibilityIdentifier("settings.config.Browser tools")
    }

    private var toolsEnabledBinding: Binding<Bool> {
        Binding(
            get: { optimisticToolsEnabled ?? agentTools.enabled },
            set: setToolsEnabled)
    }

    private func setToolsEnabled(_ enabled: Bool) {
        Haptics.selection()
        optimisticToolsEnabled = enabled
        let patch = AgentToolsConfig.masterPatch(
            enabled: enabled,
            supportsToolsConfig: hostSettings.supportsDaemonToolsConfig)
        let generation = masterToolsSaveGeneration + 1
        masterToolsSaveGeneration = generation
        Task {
            _ = await hostSettings.save(patch)
            // On success the config now holds the new value; on failure this reverts. A later
            // tap owns the optimistic value now, so an earlier save leaves it alone.
            guard masterToolsSaveGeneration == generation else { return }
            optimisticToolsEnabled = nil
        }
    }

    private func groupBinding(_ group: AgentToolGroup) -> Binding<Bool> {
        Binding(
            get: { optimisticToolGroups[group] ?? agentTools.groups[group] },
            set: { enabled in setToolGroup(group, enabled: enabled) })
    }

    private func setToolGroup(_ group: AgentToolGroup, enabled: Bool) {
        Haptics.selection()
        guard
            let patch = AgentToolsConfig.groupPatch(
                group, enabled: enabled,
                supportsToolsConfig: hostSettings.supportsDaemonToolsConfig)
        else { return }
        // Only flip once the host can take the change; an optimistic value over a patch that never
        // ships would stay on screen as if saved.
        optimisticToolGroups[group] = enabled
        let generation = (groupToolsSaveGenerations[group] ?? 0) + 1
        groupToolsSaveGenerations[group] = generation
        Task {
            _ = await hostSettings.save(patch)
            // A later tap owns the optimistic value now, so an earlier save leaves it alone.
            guard groupToolsSaveGenerations[group] == generation else { return }
            optimisticToolGroups[group] = nil
        }
    }

    // MARK: System prompt

    private var appendPromptBinding: Binding<String> {
        Binding(
            get: { appendPromptDraft ?? hostSettings.config?.appendSystemPrompt ?? "" },
            set: { appendPromptDraft = $0 })
    }

    private var appendPromptDirty: Bool {
        guard let draft = appendPromptDraft else { return false }
        return draft != (hostSettings.config?.appendSystemPrompt ?? "")
    }

    private func saveAppendPrompt() {
        guard let draft = appendPromptDraft else { return }
        appendPromptSaving = true
        Task {
            var patch = DaemonConfigPatch()
            patch.appendSystemPrompt = draft
            let ok = await hostSettings.save(patch)
            appendPromptSaving = false
            if ok {
                appendPromptDraft = nil
                Haptics.success()
            }
            appendPromptFocused = false
        }
    }

    // MARK: Restart recovery

    private var resumeOnStartupEnabled: Bool {
        hostSettings.config?.resumeOnStartup == true
    }
}

#endif

#if canImport(UIKit)
import PaseoStore
import SwiftUI
import UIKit

/// The full new-workspace sheet in ClaudeUI's sheet chrome: pick a project (defaulting to the
/// selected workspace's project), an optional name, isolation (Local vs New worktree), the base
/// branch to fork from (free text, current branch prefilled — the store exposes branch
/// suggestions only per checkout, which this sheet does not have), and an optional first prompt,
/// which creates an agent in the new workspace right away with the catalogue's provider defaults.
struct ClaudeNewWorkspaceSheet: View {
    let session: HostSession
    let defaultProjectId: String?
    /// `agentId` when a first prompt produced an agent; `message` carries a toast line for
    /// partial failures (e.g. the workspace was created but the agent couldn't start).
    var onCreated: (String?, String?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var projectId: String?
    @State private var name = ""
    @State private var isolation: Isolation = .worktree
    @State private var baseBranchText = ""
    @State private var prompt = ""
    @State private var busyStep: BusyStep?

    enum Isolation: String, CaseIterable, Identifiable {
        case local
        case worktree

        var id: String { rawValue }

        var title: String {
            switch self {
            case .local: "Local"
            case .worktree: "New worktree"
            }
        }
    }

    enum BusyStep {
        case workspace
        case agent

        var label: String {
            switch self {
            case .workspace: "Creating workspace…"
            case .agent: "Creating agent…"
            }
        }
    }

    private var directory: WorkspaceDirectory { session.workspaceDirectory }
    private var catalog: AgentControlStore { session.agentControl }
    private var projects: [WorkspaceProjectDescriptor] { directory.projects }

    private var selectedProjectId: String {
        projectId ?? defaultProjectId ?? projects.first?.projectId ?? ""
    }

    private var selectedProject: WorkspaceProjectDescriptor? {
        projects.first { $0.projectId == selectedProjectId }
    }

    private var isGitProject: Bool { selectedProject?.projectKind == .git }

    /// Worktree isolation needs both a git checkout and a host that can create worktrees;
    /// upstream uses the same `supportsMultiplicity && worktreeSupport != "unsupported"` pair.
    /// A non-git directory hides the Isolation control; a git project on a host without
    /// multiplicity shows Local with the worktree option disabled.
    private var canCreateWorktree: Bool { isGitProject && directory.supportsWorkspaceCreate }

    private var defaultIsolation: Isolation { canCreateWorktree ? .worktree : .local }

    /// The branch a worktree forks from: the project's local (non-worktree) checkout branch,
    /// else any branch the directory carries, else "main". Used to prefill the base-branch field.
    private var currentBranch: String {
        let projectId = selectedProject?.projectId
        let workspaces = directory.workspaces.filter { $0.projectId == projectId }
        if let branch = workspaces.first(where: { $0.workspaceKind != .worktree && $0.branch != nil })?
            .branch
        {
            return branch
        }
        return workspaces.compactMap(\.branch).first ?? "main"
    }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var trimmedPrompt: String {
        prompt.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Any field the user touched: the sheet asks before discarding.
    private var isDirty: Bool {
        !trimmedName.isEmpty || !trimmedPrompt.isEmpty || isolation != defaultIsolation
            || projectId != nil || baseBranchText != currentBranch
    }

    private var canCreate: Bool {
        guard busyStep == nil, selectedProject != nil else { return false }
        if isolation == .worktree { return canCreateWorktree }
        return true
    }

    var body: some View {
        SheetScaffold(
            "New workspace",
            detents: .large,
            confirm: SheetConfirm(
                "Create workspace", isEnabled: canCreate, isWorking: busyStep != nil,
                identifier: "newWorkspace.create"
            ) {
                create()
            }
        ) {
            ScrollView {
                VStack(spacing: 12) {
                    RowGroup {
                        HStack(spacing: 12) {
                            Text("Project")
                                .font(.paseo(.body))
                            Spacer(minLength: 8)
                            Picker(
                                "Project",
                                selection: Binding(
                                    get: { selectedProjectId },
                                    set: { projectId = $0 })
                            ) {
                                ForEach(projects) { project in
                                    Text(
                                        project.projectCustomName ?? project.projectDisplayName
                                    )
                                    .tag(project.projectId)
                                }
                            }
                            .pickerStyle(.menu)
                            .font(.paseo(.callout))
                        }
                        .padding(.horizontal, 16)
                        .frame(minHeight: 52)
                        RowDivider()
                        HStack(spacing: 12) {
                            // The field carries the name VoiceOver reads; the visible label would repeat it.
                            Text("Name")
                                .font(.paseo(.body))
                                .accessibilityHidden(true)
                            Spacer(minLength: 8)
                            TextField("Name", text: $name, prompt: Text("Optional"))
                                .font(.paseo(.body))
                                .multilineTextAlignment(.trailing)
                                .textInputAutocapitalization(.words)
                        }
                        .padding(.horizontal, 16)
                        .frame(minHeight: 52)
                    }
                    // A non-git directory has no worktree to make, so the Isolation control is
                    // hidden entirely. A git project on a host without multiplicity still shows
                    // it with the worktree option disabled and the reason below.
                    if isGitProject {
                        isolationSection
                    }
                    if isolation == .worktree && canCreateWorktree {
                        baseBranchSection
                    }
                    promptSection
                    if let error = directory.actionError {
                        InlineBanner(.failure, title: error)
                    }
                    if let error = catalog.actionError {
                        InlineBanner(.failure, title: error)
                    }
                }
                .padding(.horizontal, Space.lg)
                .padding(.bottom, Space.md)
                .sheetDirty(isDirty)
            }
        }
        .onAppear {
            baseBranchText = currentBranch
            if !canCreateWorktree { isolation = .local }
        }
        .onChange(of: selectedProjectId) { _, _ in
            baseBranchText = currentBranch
            if !canCreateWorktree { isolation = .local }
        }
    }

    private var isolationSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Isolation")
                .font(.paseo(.footnote, weight: .medium))
                .foregroundStyle(Palette.secondaryInk)
                .padding(.leading, 4)
            HStack(spacing: 2) {
                ForEach(Isolation.allCases) { option in
                    Button {
                        guard option == .local || directory.supportsWorkspaceCreate else { return }
                        Haptics.selection()
                        isolation = option
                    } label: {
                        Text(option.title)
                            .font(.paseo(.callout, weight: isolation == option ? .medium : .regular))
                            .foregroundStyle(
                                isolation == option ? Palette.background : Palette.ink)
                            .frame(maxWidth: .infinity)
                            .frame(minHeight: 32)
                            .background(
                                isolation == option ? Palette.ink : Color.clear, in: .capsule)
                            .opacity(
                                option == .worktree && !directory.supportsWorkspaceCreate ? 0.4 : 1)
                            // The capsule stays 32 pt; the tap target around it is 44.
                            .frame(minHeight: 44)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isolation == option ? .isSelected : [])
                    .disabled(option == .worktree && !directory.supportsWorkspaceCreate)
                    .accessibilityLabel(option.title)
                }
            }
            .padding(3)
            .background(Palette.chip, in: .capsule)
            if !directory.supportsWorkspaceCreate {
                Text("This host can't create worktrees; new sessions open the project root.")
                    .font(.paseo(.caption))
                    .foregroundStyle(Palette.captionInk)
                    .padding(.leading, 4)
            }
        }
    }

    private var baseBranchSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Branch off")
                .font(.paseo(.footnote, weight: .medium))
                .foregroundStyle(Palette.secondaryInk)
                .padding(.leading, 4)
            RowGroup {
                HStack(spacing: 12) {
                    Text("Branch")
                        .font(.paseo(.body))
                        .accessibilityHidden(true)
                    Spacer(minLength: 8)
                    TextField(
                        "Branch", text: $baseBranchText,
                        prompt: Text("main").foregroundStyle(Palette.secondaryInk)
                    )
                    .font(.paseo(.code))
                    .multilineTextAlignment(.trailing)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                }
                .padding(.horizontal, 16)
                .frame(minHeight: 52)
            }
            Text("The new worktree forks from this branch. The host reports no branch list here; type one.")
                .font(.paseo(.caption))
                .foregroundStyle(Palette.captionInk)
                .padding(.horizontal, 4)
        }
    }

    private var promptSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("First prompt")
                .font(.paseo(.footnote, weight: .medium))
                .foregroundStyle(Palette.secondaryInk)
                .padding(.leading, 4)
                .accessibilityHidden(true)
            RowGroup {
                VStack(alignment: .leading, spacing: 6) {
                    TextField(
                        "First prompt", text: $prompt,
                        prompt: Text("What should the agent do?").foregroundStyle(Palette.secondaryInk),
                        axis: .vertical
                    )
                    .font(.paseo(.callout))
                    .lineLimit(1...4)
                    Text("Creates an agent right away with this host's default provider, model and mode.")
                        .font(.paseo(.caption2))
                        .foregroundStyle(Palette.captionInk)
                }
                .padding(12)
            }
        }
    }

    private func create() {
        guard let project = selectedProject else { return }
        let title = trimmedName.isEmpty ? nil : trimmedName
        let prompt = trimmedPrompt
        let source: NewWorkspaceSource
        // Only a git project on a worktree-capable host may branch off; anything else (the
        // Create button is disabled in that state) falls back to a local workspace rather than
        // sending a `.branchOff` the daemon would reject.
        if isolation == .worktree && canCreateWorktree {
            let typed = baseBranchText.trimmingCharacters(in: .whitespacesAndNewlines)
            let base = typed.isEmpty ? currentBranch : typed
            let baseRef = base.hasPrefix("refs/") ? base : "refs/heads/\(base)"
            let branchName = branchSlug(trimmedName) ?? "workspace-\(Int(Date().timeIntervalSince1970))"
            source = .branchOff(baseRef: baseRef, branchName: branchName, worktreeSlug: branchName)
        } else {
            source = .local
        }
        busyStep = .workspace
        Task {
            let created = await directory.createWorkspace(in: project, source: source, title: title)
            guard let workspace = created else {
                busyStep = nil
                return
            }
            var agentId: String?
            var message: String?
            if !prompt.isEmpty {
                busyStep = .agent
                agentId = await createAgent(in: workspace, prompt: prompt)
                if agentId == nil {
                    message = catalog.actionError ?? "Workspace created — but the agent couldn't start."
                }
            }
            await session.refreshAgents()
            onCreated(agentId, message)
            dismiss()
        }
    }

    /// Provider defaults as the new-agent sheet computes them: the first ready provider, its
    /// default model, thinking level and mode.
    private func createAgent(in workspace: WorkspaceDescriptor, prompt: String) async -> String? {
        let needsLoad: Bool
        switch catalog.phase {
        case .idle, .failed: needsLoad = true
        case .loading, .ready: needsLoad = catalog.providers.isEmpty
        }
        if needsLoad { await catalog.loadCatalog() }
        guard let providerId = catalog.readyProviders.first?.provider else {
            return nil
        }
        guard let model = catalog.defaultModel(forProvider: providerId) else {
            return nil
        }
        let thinking = model.defaultThinkingOptionId
        let mode =
            catalog.provider(providerId)?.defaultModeId
            ?? catalog.modes(forProvider: providerId).first?.id
        return await catalog.createAgent(
            cwd: workspace.cwd, workspaceId: workspace.id, provider: providerId, model: model.id,
            modeId: mode, thinkingOptionId: thinking, prompt: prompt)
    }

    /// Lowercase, non-alphanumerics collapsed to single dashes, trimmed; nil when nothing is left.
    private func branchSlug(_ raw: String) -> String? {
        let mapped = raw.lowercased().map { character -> Character in
            character.isLetter || character.isNumber ? character : "-"
        }
        var slug = String(mapped)
        while slug.contains("--") {
            slug = slug.replacing("--", with: "-")
        }
        slug = slug.trimmingCharacters(in: CharacterSet(charactersIn: "-."))
        if slug.isEmpty { return nil }
        return String(slug.prefix(40))
    }
}
#endif

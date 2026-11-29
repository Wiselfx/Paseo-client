#if canImport(UIKit)
import Foundation
import PaseoStore
import SwiftUI
import UIKit

/// The full new-workspace sheet in ClaudeUI's sheet chrome: pick a project (defaulting to the
/// selected workspace's project), an optional name, isolation (project directory, a new worktree
/// or an existing worktree), the worktree action and branch to start from, and an optional first
/// prompt, which creates an agent in the new workspace right away with the catalogue's provider
/// defaults.
///
/// Upstream: `packages/app/src/screens/new-workspace/form/index.tsx` and
/// `existing-worktrees.ts` (GT15, GT17). An existing worktree is a local workspace at that path,
/// not a third wire isolation. Checking out a branch another worktree holds moves to that
/// worktree, because git keeps a branch in one worktree at a time.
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
    @State private var worktrees: [CheckoutWorktree] = []
    @State private var selectedWorktreePath: String?
    @State private var isLoadingWorktrees = false
    @State private var prompt = ""
    @State private var busyStep: BusyStep?

    enum Isolation: String, Identifiable {
        case local
        case worktree
        case existingWorktree

        var id: String { rawValue }

        var title: String {
            switch self {
            case .local: "Project directory"
            case .worktree: "New worktree"
            case .existingWorktree: "Existing worktree"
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

    /// The isolation choices that can apply: an existing worktree only when the host lists
    /// worktrees and there is one to reuse. Upstream leaves the option out, not disabled.
    private var isolationOptions: [Isolation] {
        guard directory.supportsWorkspaceCreate else { return [.local] }
        if directory.supportsCheckoutWorktreeList, !existingWorktrees.isEmpty {
            return [.local, .worktree, .existingWorktree]
        }
        return [.local, .worktree]
    }

    /// Every git worktree except the project directory itself, newest first (upstream
    /// `useExistingWorktrees`).
    private var existingWorktrees: [CheckoutWorktree] {
        worktrees
            .filter { !$0.containsCwd }
            .sorted { ($0.createdAtDate ?? .distantPast) > ($1.createdAtDate ?? .distantPast) }
    }

    private var selectedWorktree: CheckoutWorktree? {
        existingWorktrees.first { $0.path == selectedWorktreePath }
    }

    private var worktreeListKey: String {
        "\(selectedProjectId)|\(directory.supportsCheckoutWorktreeList)"
    }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var trimmedPrompt: String {
        prompt.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Any field the user touched: the sheet asks before discarding.
    private var isDirty: Bool {
        !trimmedName.isEmpty || !trimmedPrompt.isEmpty || isolation != .worktree
            || projectId != nil || baseBranchText != currentBranch
    }

    private var canCreate: Bool {
        guard busyStep == nil, selectedProject != nil else { return false }
        switch isolation {
        case .local:
            return true
        case .existingWorktree:
            return selectedWorktree != nil
        case .worktree:
            return directory.supportsWorkspaceCreate
        }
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
                    isolationSection
                    if isolation == .worktree {
                        baseBranchSection
                    }
                    if isolation == .existingWorktree {
                        existingWorktreeSection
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
            if !directory.supportsWorkspaceCreate { isolation = .local }
        }
        .onChange(of: selectedProjectId) { _, _ in
            baseBranchText = currentBranch
            selectedWorktreePath = nil
        }
        .task(id: worktreeListKey) {
            await loadWorktrees()
        }
        .onChange(of: isolation) { _, _ in
            if isolation == .existingWorktree, selectedWorktreePath == nil {
                selectedWorktreePath = existingWorktrees.first?.path
            }
        }
    }

    private var isolationSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Isolation")
                .font(.paseo(.footnote, weight: .medium))
                .foregroundStyle(Palette.secondaryInk)
                .padding(.leading, 4)
            RowGroup {
                HStack(spacing: 12) {
                    Spacer(minLength: 8)
                    Picker("Isolation", selection: $isolation) {
                        ForEach(isolationOptions) { option in
                            Text(option.title).tag(option)
                        }
                    }
                    .pickerStyle(.menu)
                    .font(.paseo(.callout))
                }
                .padding(.horizontal, 16)
                .frame(minHeight: 52)
            }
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
            Text("The new worktree forks from this branch.")
                .font(.paseo(.caption))
                .foregroundStyle(Palette.captionInk)
                .padding(.horizontal, 4)
        }
    }

    private var existingWorktreeSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Existing worktree")
                .font(.paseo(.footnote, weight: .medium))
                .foregroundStyle(Palette.secondaryInk)
                .padding(.leading, 4)
            RowGroup {
                HStack(spacing: 12) {
                    Spacer(minLength: 8)
                    if isLoadingWorktrees && existingWorktrees.isEmpty {
                        InlineProgress()
                    } else if existingWorktrees.isEmpty {
                        Text("No worktrees")
                            .font(.paseo(.callout))
                            .foregroundStyle(Palette.secondaryInk)
                    } else {
                        Picker("Worktree", selection: $selectedWorktreePath) {
                            ForEach(existingWorktrees) { worktree in
                                Text(worktree.displayName).tag(Optional(worktree.path))
                            }
                        }
                        .pickerStyle(.menu)
                        .font(.paseo(.callout))
                    }
                }
                .padding(.horizontal, 16)
                .frame(minHeight: 52)
            }
            if let selectedWorktree {
                Text(selectedWorktree.path)
                    .font(.paseo(.caption))
                    .foregroundStyle(Palette.captionInk)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .padding(.horizontal, 4)
            }
            Text("Runs a local workspace in a git worktree Paseo did not create. Paseo never removes it.")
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
        switch isolation {
        case .local:
            source = .local
        case .existingWorktree:
            guard let worktree = selectedWorktree else { return }
            // An existing worktree is a local workspace at its path, not a wire isolation.
            source = .directory(path: worktree.path)
        case .worktree:
            let typed = baseBranchText.trimmingCharacters(in: .whitespacesAndNewlines)
            let base = typed.isEmpty ? currentBranch : typed
            let baseRef = base.hasPrefix("refs/") ? base : "refs/heads/\(base)"
            let branchName =
                branchSlug(trimmedName) ?? "workspace-\(Int(Date().timeIntervalSince1970))"
            source = .branchOff(
                baseRef: baseRef, branchName: branchName, worktreeSlug: branchName)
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

    // MARK: Worktree and branch lists

    /// Loads the project's git worktrees for the Existing worktree choice. Omitted on hosts
    /// without `features.checkoutWorktreeList`.
    private func loadWorktrees() async {
        guard directory.supportsCheckoutWorktreeList, let project = selectedProject else {
            isLoadingWorktrees = false
            worktrees = []
            selectedWorktreePath = nil
            return
        }
        isLoadingWorktrees = true
        let loaded = await directory.worktrees(in: project)
        guard !Task.isCancelled else { return }
        isLoadingWorktrees = false
        worktrees = loaded
        if !existingWorktrees.contains(where: { $0.path == selectedWorktreePath }) {
            selectedWorktreePath = existingWorktrees.first?.path
        }
        if isolation == .existingWorktree, existingWorktrees.isEmpty {
            isolation = .worktree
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

private extension CheckoutWorktree {
    /// The branch it has checked out, or its directory name when HEAD is detached
    /// (upstream `directoryNameOf`).
    var displayName: String {
        if let branchName, !branchName.isEmpty { return branchName }
        return URL(fileURLWithPath: path).lastPathComponent
    }
}
#endif

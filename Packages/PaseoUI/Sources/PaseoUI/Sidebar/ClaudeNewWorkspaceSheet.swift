#if canImport(UIKit)
import Foundation
import PaseoStore
import SwiftUI
import UIKit

/// The full new-workspace sheet in ClaudeUI's sheet chrome: pick a project (defaulting to the
/// selected workspace's project), an optional name, what to launch (a chat agent or a terminal),
/// isolation (project directory, a new worktree or an existing worktree), the worktree action and
/// branch to start from, and the first prompt (a chat agent) or command (a terminal).
///
/// Upstream: `packages/app/src/screens/new-workspace/form/index.tsx` and
/// `packages/app/src/screens/new-workspace/existing-worktrees.ts` (GT15, GT17), plus
/// `packages/app/src/screens/new-workspace/form/launch-control.tsx` and
/// `packages/app/src/screens/new-workspace-terminal.ts` (SA28). An existing worktree is a local
/// workspace at that path, not a third wire isolation. Checking out a branch another worktree
/// holds moves to that worktree, because git keeps a branch in one worktree at a time.
///
/// A terminal launch creates the workspace with no agent, then a terminal in it. Terminal profiles
/// (GT48) are not built yet, so the only terminal choice is the daemon's default shell; the typed
/// text is a command typed at that shell, not argv. The chat prompt and the terminal command live
/// in separate state, so switching launch never carries one into the other.
struct ClaudeNewWorkspaceSheet: View {
    let session: HostSession
    let defaultProjectId: String?
    /// A `/new?name=` link's workspace name; typed over by the user in the Name field.
    var initialName: String? = nil
    /// What the flow produced: an agent for a chat launch, or a workspace and terminal for a
    /// terminal launch, plus a toast line for partial failures.
    var onCreated: (NewWorkspaceResult) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.pureBlack) private var pureBlack
    @Environment(\.themeChoice) private var themeChoice
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var projectId: String?
    @State private var name = ""
    @State private var isolation: Isolation = .worktree
    @State private var worktreeAction: WorktreeAction = .branchOff
    @State private var baseBranchText = ""
    @State private var worktrees: [CheckoutWorktree] = []
    @State private var selectedWorktreePath: String?
    @State private var branchOptions: [BranchSuggestion] = []
    @State private var isLoadingWorktrees = false
    @State private var prompt = ""
    /// What Create starts in the new workspace. Upstream `LaunchTarget`
    /// (`packages/app/src/new-workspace-launch/target.ts`).
    @State private var launch: Launch = .chat
    /// The terminal command, kept apart from the chat prompt so switching launch never leaks one
    /// into the other (upstream's launch-only draft gotcha).
    @State private var terminalCommand = ""
    @State private var busyStep: BusyStep?
    /// A held branch at Create: said under the form instead of letting the daemon cut
    /// "<branch>-1" (upstream `BranchInWorktreeError`).
    @State private var checkoutConflict: String?
    /// Whether the new worktree starts from a branch or from a forge change request.
    @State private var startRef: StartRef = .branch
    /// The picked PR/MR, when `startRef` is `.changeRequest`.
    @State private var selectedChangeRequest: ForgeSearchItem?
    @State private var showChangeRequestPicker = false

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

    /// What Create launches in the new workspace: a chat agent with the first prompt, or a
    /// terminal running the typed command. Upstream `LaunchTarget` exposes Chat, the blank
    /// terminal and each saved terminal profile; profiles (GT48) are not built yet, so there are
    /// only the first two.
    enum Launch: String, CaseIterable, Identifiable {
        case chat
        case terminal

        var id: String { rawValue }

        var title: String {
            switch self {
            case .chat: "Chat"
            case .terminal: "Terminal"
            }
        }
    }

    /// What a new worktree does with the picked branch: start a new branch from it, or work on
    /// that branch itself. Upstream `RefAction`; gated on `features.worktreeRefActions`.
    enum WorktreeAction: String, CaseIterable, Identifiable {
        case branchOff
        case checkout

        var id: String { rawValue }

        var title: String {
            switch self {
            case .branchOff: "Branch off"
            case .checkout: "Check out"
            }
        }
    }

    /// What a new worktree starts from. Upstream's ref picker has a Branches / Pull requests
    /// list toggle; a picked change request is checked out (its default action).
    enum StartRef: String, CaseIterable, Identifiable {
        case branch
        case changeRequest

        var id: String { rawValue }

        func title(isMergeRequest: Bool) -> String {
            switch self {
            case .branch: "Branch"
            case .changeRequest: isMergeRequest ? "Merge request" : "Pull request"
            }
        }
    }

    enum BusyStep: Equatable {
        case workspace
        case agent
        case terminal

        var label: String {
            switch self {
            case .workspace: "Creating workspace…"
            case .agent: "Creating agent…"
            case .terminal: "Starting terminal…"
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

    /// The project's forge, from a workspace row that carries it. Unknown reads as GitHub,
    /// matching the composer's `forgeId`.
    private var projectForge: String? {
        directory.workspaces.first {
            $0.projectId == selectedProjectId && !($0.forge ?? "").isEmpty
        }?.forge
    }

    /// A GitLab project calls change requests merge requests; a picked row's own forge wins.
    private var isMergeRequest: Bool {
        (selectedChangeRequest?.forge ?? projectForge)?.lowercased() == "gitlab"
    }

    /// The picked change request's row label: "#42 Title", as the forge search draws it.
    private var changeRequestLabel: String? {
        guard let item = selectedChangeRequest, let number = item.number else { return nil }
        return "#\(number) \(item.title)"
    }

    /// The branch as git names it: the sheet's field may carry a full ref.
    private var checkedOutBranchName: String {
        Self.branchName(fromRef: baseBranchText.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// The worktree that already holds `baseBranchText`, when checking it out would collide.
    private var branchHolder: CheckoutWorktree? {
        guard startRef == .branch, worktreeAction == .checkout, !checkedOutBranchName.isEmpty
        else { return nil }
        return worktrees.first { $0.branchName == checkedOutBranchName }
    }

    private var worktreeListKey: String {
        "\(selectedProjectId)|\(directory.supportsCheckoutWorktreeList)"
    }

    private var branchListKey: String {
        "\(selectedProjectId)|\(isolation.rawValue)"
    }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var trimmedPrompt: String {
        prompt.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var trimmedCommand: String {
        terminalCommand.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Any field the user touched: the sheet asks before discarding.
    private var isDirty: Bool {
        !trimmedName.isEmpty || !trimmedPrompt.isEmpty || !trimmedCommand.isEmpty
            || launch != .chat || isolation != defaultIsolation
            || worktreeAction != .branchOff || projectId != nil
            || baseBranchText != currentBranch || startRef != .branch
            || selectedChangeRequest != nil
    }

    private var canCreate: Bool {
        guard busyStep == nil, selectedProject != nil else { return false }
        switch isolation {
        case .local:
            return true
        case .existingWorktree:
            return selectedWorktree != nil
        case .worktree:
            guard canCreateWorktree else { return false }
            if startRef == .changeRequest {
                return selectedChangeRequest?.number != nil
            }
            // Checking out needs a branch name; branching off falls back to the current branch.
            return worktreeAction == .branchOff || !checkedOutBranchName.isEmpty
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
                    // A non-git directory has no worktree to make, so the Isolation control is
                    // hidden entirely. A git project on a host without multiplicity still shows
                    // it with the worktree option disabled and the reason below.
                    if isGitProject {
                        isolationSection
                    }
                    if isolation == .worktree && canCreateWorktree {
                        baseBranchSection
                    }
                    if isolation == .existingWorktree {
                        existingWorktreeSection
                    }
                    launchSection
                    promptSection
                    // Says what Create is doing while the workspace, agent or terminal is made;
                    // the button's spinner alone leaves the several-second wait unexplained.
                    if let busyStep {
                        HStack(spacing: Space.sm) {
                            ProgressView().controlSize(.small)
                            Text(busyStep.label)
                                .font(.paseo(.footnote))
                                .foregroundStyle(Palette.secondaryInk)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 4)
                        .transition(.opacity)
                    }
                    if let checkoutConflict {
                        InlineBanner(.failure, title: checkoutConflict)
                    }
                    if let error = directory.actionError {
                        InlineBanner(.failure, title: error)
                    }
                    if let error = catalog.actionError {
                        InlineBanner(.failure, title: error)
                    }
                }
                .padding(.horizontal, Space.lg)
                .padding(.bottom, Space.md)
                .animation(
                    Motion.fade.resolved(reduceMotion: reduceMotion), value: busyStep)
                .sheetDirty(isDirty)
            }
        }
        .onAppear {
            baseBranchText = currentBranch
            if !canCreateWorktree { isolation = .local }
            if let initialName, name.isEmpty { name = initialName }
            if !directory.supportsWorkspaceCreate { isolation = .local }
        }
        .onChange(of: selectedProjectId) { _, _ in
            baseBranchText = currentBranch
            if !canCreateWorktree { isolation = .local }
            selectedWorktreePath = nil
            selectedChangeRequest = nil
        }
        .task(id: worktreeListKey) {
            await loadWorktrees()
        }
        .task(id: branchListKey) {
            await loadBranches()
        }
        .onChange(of: isolation) { _, _ in
            checkoutConflict = nil
            if isolation == .existingWorktree, selectedWorktreePath == nil {
                selectedWorktreePath = existingWorktrees.first?.path
            }
        }
        .onChange(of: startRef) { _, _ in
            checkoutConflict = nil
        }
        .onChange(of: baseBranchText) { _, _ in
            checkoutConflict = nil
        }
        .onChange(of: worktreeAction) { _, _ in
            checkoutConflict = nil
        }
        .onChange(of: worktrees) { _, _ in
            applyBranchHolderIfNeeded()
        }
        // The New-workspace starting-ref picker: only change requests, recent ones first
        // (upstream's ref picker "Pull requests" list, `useForgeSearchQuery` with
        // `kinds: ["change_request"]`).
        .sheet(isPresented: $showChangeRequestPicker) {
            ForgeSearchPicker(
                session: session,
                cwd: selectedProject?.projectRootPath ?? "",
                isMergeRequest: isMergeRequest,
                onPick: { item in
                    selectedChangeRequest = item
                    showChangeRequestPicker = false
                },
                selectedIds: selectedChangeRequest.map { [$0.id] } ?? [],
                scope: .changeRequests)
        }
    }

    private var launchSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Launch")
                .font(.paseo(.footnote, weight: .medium))
                .foregroundStyle(Palette.secondaryInk)
                .padding(.leading, 4)
                // The Picker below carries the label VoiceOver reads; the header repeats it.
                .accessibilityHidden(true)
            RowGroup {
                HStack(spacing: 12) {
                    Spacer(minLength: 8)
                    Picker("Launch", selection: $launch) {
                        ForEach(Launch.allCases) { option in
                            Text(option.title).tag(option)
                        }
                    }
                    .pickerStyle(.menu)
                    .font(.paseo(.callout))
                }
                .padding(.horizontal, 16)
                .frame(minHeight: 52)
            }
            Text(launchCaption)
                .font(.paseo(.caption))
                .foregroundStyle(Palette.secondaryInk)
                .padding(.horizontal, 4)
        }
    }

    private var launchCaption: String {
        switch launch {
        case .chat: "Creates a chat agent in the new workspace."
        case .terminal: "Opens a terminal in the new workspace. No chat agent is created."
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
                    .foregroundStyle(Palette.secondaryInk)
                    .padding(.leading, 4)
            }
        }
    }

    private var baseBranchSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Worktree")
                .font(.paseo(.footnote, weight: .medium))
                .foregroundStyle(Palette.secondaryInk)
                .padding(.leading, 4)
            RowGroup {
                // Upstream's ref picker has Branches / Pull requests lists; this is that choice.
                HStack(spacing: 12) {
                    Text("Start from")
                        .font(.paseo(.body))
                        .accessibilityHidden(true)
                    Spacer(minLength: 8)
                    Picker("Start from", selection: $startRef) {
                        ForEach(StartRef.allCases) { option in
                            Text(option.title(isMergeRequest: isMergeRequest)).tag(option)
                        }
                    }
                    .pickerStyle(.menu)
                    .font(.paseo(.callout))
                    .accessibilityIdentifier("newWorkspace.startRef")
                }
                .padding(.horizontal, 16)
                .frame(minHeight: 52)
                RowDivider()
                if startRef == .branch {
                    branchRefRows
                } else {
                    changeRequestRow
                }
            }
            Text(startRef == .branch ? branchCaption : changeRequestCaption)
                .font(.paseo(.caption))
                .foregroundStyle(Palette.secondaryInk)
                .padding(.horizontal, 4)
        }
    }

    /// The branch half of the starting-ref picker: the worktree action and the branch field.
    @ViewBuilder private var branchRefRows: some View {
        if directory.supportsWorktreeRefActions {
            HStack(spacing: 12) {
                Text("Action")
                    .font(.paseo(.body))
                    .accessibilityHidden(true)
                Spacer(minLength: 8)
                Picker("Action", selection: $worktreeAction) {
                    ForEach(WorktreeAction.allCases) { action in
                        Text(action.title).tag(action)
                    }
                }
                .pickerStyle(.menu)
                .font(.paseo(.callout))
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 52)
            RowDivider()
        }
        HStack(spacing: 8) {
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
            if directory.supportsWorktreeRefActions, !branchOptions.isEmpty {
                Menu("Choose a branch", systemImage: "chevron.up.chevron.down") {
                    ForEach(branchOptions, id: \.name) { branch in
                        Button(branch.name) { chooseBranch(branch.name) }
                    }
                }
                .labelStyle(.iconOnly)
                .accessibilityIdentifier("newWorkspace.branchSuggestions")
            }
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 52)
    }

    /// The change-request half: what the forge search picked, or a prompt to choose one.
    private var changeRequestRow: some View {
        Button {
            // The search runs in the project's checkout; without one there is nothing to search.
            guard selectedProject != nil else { return }
            showChangeRequestPicker = true
        } label: {
            HStack(spacing: 8) {
                Text(changeRequestLabel ?? changeRequestPlaceholder)
                    .font(.paseo(.callout))
                    .foregroundStyle(changeRequestLabel == nil ? Palette.secondaryInk : Palette.ink)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.glyph(.small))
                    .foregroundStyle(Palette.secondaryInk)
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 52)
            .contentShape(.rect)
        }
        .buttonStyle(.paseoRow)
        .accessibilityLabel(changeRequestPlaceholder)
        .accessibilityValue(changeRequestLabel ?? "")
        .accessibilityIdentifier("newWorkspace.changeRequest")
    }

    private var changeRequestPlaceholder: String {
        isMergeRequest ? "Choose a merge request…" : "Choose a pull request…"
    }

    private var branchCaption: String {
        if worktreeAction == .checkout {
            return "The worktree checks this branch out. Git keeps a branch in one worktree at a "
                + "time, so a branch another worktree holds opens that worktree."
        }
        return "The new worktree forks from this branch."
    }

    private var changeRequestCaption: String {
        let noun = isMergeRequest ? "merge request" : "pull request"
        return "The new worktree checks out this \(noun)'s head. "
            + "The \(noun) must be open on the host."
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
                    .foregroundStyle(Palette.secondaryInk)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .padding(.horizontal, 4)
            }
            Text(
                "Runs a local workspace in a git worktree Paseo did not create. "
                    + "Paseo never removes it."
            )
                .font(.paseo(.caption))
                .foregroundStyle(Palette.secondaryInk)
                .padding(.horizontal, 4)
        }
    }

    private var promptSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(launch == .terminal ? "Command" : "First prompt")
                .font(.paseo(.footnote, weight: .medium))
                .foregroundStyle(Palette.secondaryInk)
                .padding(.leading, 4)
                .accessibilityHidden(true)
            RowGroup {
                VStack(alignment: .leading, spacing: 6) {
                    if launch == .terminal {
                        TextField(
                            "Command", text: $terminalCommand,
                            prompt: Text("Run a command, or leave empty for a blank terminal")
                                .foregroundStyle(Palette.secondaryInk),
                            axis: .vertical
                        )
                        .font(.paseo(.code))
                        .lineLimit(1...4)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        Text(
                            "Runs in the terminal's shell, so quotes, pipes and globs "
                                + "work as usual."
                        )
                        .font(.paseo(.caption))
                        .foregroundStyle(Palette.secondaryInk)
                    } else {
                        TextField(
                            "First prompt", text: $prompt,
                            prompt: Text("What should the agent do?")
                                .foregroundStyle(Palette.secondaryInk),
                            axis: .vertical
                        )
                        .font(.paseo(.callout))
                        .lineLimit(1...4)
                        Text(
                            "Creates an agent right away with this host's default provider, "
                                + "model and mode."
                        )
                        .font(.paseo(.caption))
                        .foregroundStyle(Palette.secondaryInk)
                    }
                }
                .padding(12)
            }
        }
    }

    private func create() {
        guard let project = selectedProject else { return }
        checkoutConflict = nil
        let prompt = trimmedPrompt
        // Captured before the awaits: the view may dismiss while the workspace is being created.
        let launch = self.launch
        let command = trimmedCommand
        // A terminal launch with no name names the workspace and its branch after the command,
        // as upstream does with `namingPrompt`: a branch called `npm-run-dev` beats a random
        // slug. The name field always wins, and a blank terminal has nothing to seed from.
        let naming = trimmedName.isEmpty && launch == .terminal ? command : trimmedName
        let title = naming.isEmpty ? nil : naming
        let source: NewWorkspaceSource
        switch isolation {
        case .local:
            source = .local
        case .existingWorktree:
            guard let worktree = selectedWorktree else { return }
            // An existing worktree is a local workspace at its path, not a wire isolation.
            source = .directory(path: worktree.path)
        case .worktree where !canCreateWorktree:
            // A non-git or worktree-incapable host falls back to local (the Create button is
            // disabled in this state) rather than sending a `.branchOff` the daemon rejects.
            source = .local
        case .worktree:
            if startRef == .changeRequest {
                // A picked PR/MR is checked out (upstream's default action for a change request).
                // Git only refuses a branch another worktree holds, and that check is for
                // branches, so a change request never collides here.
                guard let item = selectedChangeRequest, let number = item.number else { return }
                source = .changeRequest(
                    forge: item.forge, number: number, projectPath: item.projectPath,
                    headRefName: item.headRefName)
                break
            }
            if let holder = branchHolder {
                // Git keeps a branch in one worktree at a time; the daemon would silently cut
                // "<branch>-1". Say where it is, as upstream's BranchInWorktreeError does.
                if holder.containsCwd {
                    checkoutConflict =
                        "\(checkedOutBranchName) is already checked out in the project directory. "
                        + "Pick another branch, or use Project directory."
                } else {
                    // Upstream `BranchInWorktreeError` names the worktree's path; the branch is
                    // already the subject of the sentence.
                    checkoutConflict =
                        "\(checkedOutBranchName) is already checked out in "
                        + "\(holder.path). Pick another branch, or use Existing worktree."
                }
                return
            }
            if worktreeAction == .checkout {
                let refName = checkedOutBranchName
                guard !refName.isEmpty else { return }
                source = .checkout(refName: refName)
            } else {
                let typed = baseBranchText.trimmingCharacters(in: .whitespacesAndNewlines)
                let base = typed.isEmpty ? currentBranch : typed
                let baseRef = base.hasPrefix("refs/") ? base : "refs/heads/\(base)"
                // An unnamed workspace still needs a unique branch and worktree slug. A
                // one-second timestamp collides for two creates in the same second on one
                // project; upstream seeds this with a random `createNameId`
                // (`new-workspace-screen.tsx:981`).
                let branchName =
                    branchSlug(naming)
                    ?? "workspace-\(UUID().uuidString.prefix(8).lowercased())"
                source = .branchOff(
                    baseRef: baseRef, branchName: branchName, worktreeSlug: branchName)
            }
        }
        busyStep = .workspace
        Task {
            let created = await directory.createWorkspace(in: project, source: source, title: title)
            guard let workspace = created else {
                busyStep = nil
                Haptics.failure()
                return
            }
            var agentId: String?
            var terminalId: String?
            var message: String?
            if launch == .terminal {
                busyStep = .terminal
                if let terminal = await startTerminal(in: workspace, command: command) {
                    terminalId = terminal.id
                } else {
                    message =
                        session.terminals.error
                        ?? "Workspace created — but the terminal couldn't start."
                }
            } else {
                // A chat launch always creates an agent, even with an empty prompt: upstream
                // submits the composer with `allowEmptySubmit` and `ensureWorkspace` always
                // attaches the initial agent (`new-workspace-screen.tsx:1702,559`). The store
                // turns an empty prompt into `firstPrompt: nil` (`AgentControlStore.swift:195`).
                busyStep = .agent
                agentId = await createAgent(in: workspace, prompt: prompt)
                if agentId == nil {
                    message = catalog.actionError ?? "Workspace created — but the agent couldn't start."
                }
            }
            await session.refreshAgents()
            // A partial launch (the workspace exists but its agent or terminal did not start)
            // still failed the person's intent; buzz once, then hand the message to the shell.
            if message == nil { Haptics.success() } else { Haptics.failure() }
            onCreated(
                NewWorkspaceResult(
                    agentId: agentId, workspaceId: workspace.id, terminalId: terminalId,
                    message: message))
            dismiss()
        }
    }

    /// Creates the terminal in the new workspace and types the command at its shell prompt.
    ///
    /// A blank terminal runs no command, and the typed text is a command for the user's own shell
    /// rather than argv, so quoting, pipes and globs behave the way they do at any prompt
    /// (upstream `runCreateTerminalWorkspace`). Returns nil and leaves `session.terminals.error`
    /// set when the daemon refuses the terminal; the caller uses the returned terminal's id to
    /// open its tab, as upstream navigates to it.
    private func startTerminal(
        in workspace: WorkspaceDescriptor, command: String
    ) async -> TerminalInfo? {
        guard
            let terminal = await session.terminals.createTerminal(
                in: workspace.id, cwd: workspace.cwd,
                defaultColors: PaseoTerminalBackground.defaultColors(
                    style: colorScheme == .dark ? .dark : .light, pureBlack: pureBlack,
                    themeChoice: themeChoice))
        else { return nil }
        if !command.isEmpty {
            session.terminals.sendInput(command + "\r", to: terminal.id)
        }
        return terminal
    }

    // MARK: Worktree and branch lists

    /// Loads the project's git worktrees for the Existing worktree choice. Omitted on hosts
    /// without `features.checkoutWorktreeList`, and on a project that is not a git checkout.
    private func loadWorktrees() async {
        guard directory.supportsCheckoutWorktreeList, let project = selectedProject,
            project.projectKind == .git
        else {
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

    /// Loads branch names for the ref menu. `branch_suggestions_request` predates the worktree
    /// ref actions, so the plain branch-off flow gets suggestions on older hosts too; a project
    /// that is not a git checkout has none to offer.
    private func loadBranches() async {
        guard isolation == .worktree, let project = selectedProject,
            project.projectKind == .git
        else {
            branchOptions = []
            return
        }
        let loaded = await directory.branchSuggestions(in: project)
        guard !Task.isCancelled else { return }
        // branchDetails can name the same branch twice (local and remote); a menu row is one name.
        var seen = Set<String>()
        branchOptions = loaded.filter { seen.insert($0.name).inserted }
    }

    /// Picks a branch from the menu. Only a pick moves to the worktree that holds it; typing does
    /// not, so a branch name that starts with a held one ("main", then "main-fix") stays typable.
    private func chooseBranch(_ name: String) {
        baseBranchText = name
        applyBranchHolderIfNeeded()
    }

    /// Checking out a branch that a worktree already holds moves to that worktree (upstream
    /// `chooseRef`): git keeps a branch in one worktree at a time, and a silent `<branch>-1`
    /// copy is worse than the choice changing under the user.
    private func applyBranchHolderIfNeeded() {
        guard isolation == .worktree, let holder = branchHolder else { return }
        if holder.containsCwd {
            isolation = .local
        } else {
            selectedWorktreePath = holder.path
            isolation = .existingWorktree
        }
    }

    /// The branch a ref names: `refs/heads/main` and `refs/remotes/origin/main` both read `main`.
    /// A checkout works on the local branch, so a remote row and a local row are one choice.
    private static func branchName(fromRef ref: String) -> String {
        if ref.hasPrefix("refs/heads/") {
            return String(ref.dropFirst("refs/heads/".count))
        }
        if ref.hasPrefix("refs/remotes/") {
            let rest = ref.dropFirst("refs/remotes/".count)
            return rest.split(separator: "/", maxSplits: 1).last.map { String($0) }
                ?? String(rest)
        }
        return ref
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

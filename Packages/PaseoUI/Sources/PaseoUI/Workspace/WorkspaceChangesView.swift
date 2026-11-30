#if canImport(UIKit)
import Foundation
import SwiftUI
import UIKit
import PaseoStore

/// The "Changes" page of the workspace panel: branch and ahead/behind, the PR badge, a
/// compare switch (All changes / Uncommitted / Committed), the changed-files list, and the
/// commit/push bar. The per-file unified diff opens in `WorkspaceChangesDiffView`.
struct WorkspaceChangesView: View {
    let session: HostSession
    let checkout: CheckoutStore
    /// The open chat's agent, the default recipient for review feedback.
    var agentId: String? = nil

    /// The comparison is remembered per workspace (upstream persists it): reopening Changes, or
    /// tapping a review pill made in "vs base", lands on the diff the review was built from.
    @AppStorage private var compare: ChangesCompare
    @State private var openFile: ParsedDiffFile?
    @State private var openCommit: CheckoutCommit?
    @State private var showCommitSheet = false
    @State private var pendingDiscard: ParsedDiffFile?
    @State private var dismissedError: String?
    @State private var showCreatePRSheet = false
    @State private var createPRTitle = ""
    @State private var createPRBody = ""
    @State private var createPRFailure: String?
    @State private var mergeCandidate: PullRequestMergeMethod?
    @State private var confirmMergeLocally = false
    @State private var showBaseBranchPicker = false
    @State private var showBranchSwitcher = false
    @AppStorage(PaseoSettingsKeys.diffHideWhitespace) private var hideWhitespace = false
    @AppStorage(PaseoSettingsKeys.diffWrapLongLines) private var wrapLongLines = false
    @AppStorage(PaseoSettingsKeys.diffCollapseAllHunks) private var collapseAllHunks = false
    @AppStorage(PaseoSettingsKeys.diffSplitLayout) private var splitLayout = false
    /// The latest compare-switch reload. Each flip chains onto the previous one so quick
    /// scope toggles finish in order rather than racing.
    @State private var diffReload: Task<Void, Never>?
    /// Folders the user folded shut, keyed by full uncompressed directory path. Empty means every
    /// folder is expanded, the default. Persisted per workspace.
    @State private var collapsedFolders: Set<String>
    /// The file tree and its rows, rebuilt only when the diff snapshot or the folds change.
    @State private var treeMemo = DiffFileTreeMemo()

    init(session: HostSession, checkout: CheckoutStore, agentId: String? = nil) {
        self.session = session
        self.checkout = checkout
        self.agentId = agentId
        _collapsedFolders = State(
            initialValue: WorkspaceChangesView.readCollapsedFolders(
                workspaceId: checkout.workspaceId))
        _compare = AppStorage(
            wrappedValue: ChangesCompare.uncommitted, Self.compareKey(checkout.workspaceId))
    }

    @Environment(\.toast) private var toast
    @Environment(\.openURL) private var openURL

    /// The key the comparison is remembered under for one workspace.
    private static func compareKey(_ workspaceId: String) -> String {
        "paseo.changes.compare.\(workspaceId)"
    }

    /// The modern-diff helper for this checkout. Idempotent: the same instance is returned while
    /// the workspace is open. Created through the store (never constructed by hand).
    private var extras: WorkspaceGitExtras {
        session.gitExtras.workspace(for: checkout)
    }

    /// T15's git actions for this checkout. Created through the store (never by hand).
    private var gitActions: WorkspaceGitActions {
        session.gitExtras.gitActions(for: checkout)
    }

    /// T17's PR timeline for this checkout. Created through the store (never by hand).
    private var timeline: PullRequestTimelineStore {
        session.gitExtras.timeline(for: checkout)
    }

    /// The ref the All changes and Committed comparisons diff against. Daemons with the modern
    /// pipeline prefer `comparisonBaseRef`; everyone else uses the exact, then the plain, base ref.
    private var baseRef: String? {
        let status = checkout.status
        let modern = extras.capabilities.supportsModernDiff
        let raw = (modern ? status?.comparisonBaseRef : nil) ?? status?.baseRefExact ?? status?.baseRef
        let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }

    private var branchLabel: String {
        currentBranch ?? "Detached HEAD"
    }

    /// Forge-aware PR/MR wording. GitHub talks about pull requests, GitLab about merge requests.
    /// The payload's forge rides along even when no PR/MR is open, which is exactly when the
    /// Create action appears; the inner status only carries one while a change request exists.
    private var wording: ChangeRequestWording {
        ChangeRequestWording(
            forge: extras.prForge ?? checkout.prForge
                ?? (extras.prStatus ?? checkout.prStatus)?.forge)
    }

    /// The branch the workspace is on, or nil for a detached HEAD. Upstream's switcher has no
    /// trigger without a branch name (`branch-switcher.tsx`).
    private var currentBranch: String? {
        extras.currentBranch ?? checkout.branch
    }

    /// Git action failures (pull, update from base, merge, auto-merge) land on `gitActions`. A merge
    /// conflict has its own banner, and the Create PR sheet shows its own failure.
    private var visibleError: String? {
        let gitError =
            gitActions.lastFailure?.code == .mergeConflict || showCreatePRSheet
            ? nil : gitActions.actionError
        let error = gitError ?? extras.actionError ?? checkout.actionError
        guard let error, error != dismissedError else { return nil }
        return error
    }

    private var files: [ParsedDiffFile] { extras.files }

    /// Whether the daemon can express the all-changes comparison. The modern pipeline builds it
    /// directly; the legacy JSON route needs the `checkoutDiffAll` feature.
    private var showsAllChanges: Bool {
        extras.capabilities.supportsModernDiff || checkout.supportsDiffAll
    }

    var body: some View {
        // Until the first status lands we don't know whether this is a git repo; show the
        // scaffolding (it reads "Loading changes…") rather than flashing the not-git state.
        if !checkout.isGit && checkout.status != nil {
            notGitState
        } else {
            NavigationStack {
                root
                    .toolbarVisibility(.hidden, for: .navigationBar)
                    .navigationDestination(item: $openFile) { file in
                        WorkspaceChangesDiffView(
                            file: file, extras: extras,
                            allowsDiscard: compare == .uncommitted,
                            workspaceId: checkout.workspaceId,
                            mode: compare.mode,
                            baseRef: baseRef,
                            files: files)
                        // A different pushed file is a different screen: render, selection and
                        // hunk folds all belong to the file that was showing.
                        .id(file.path)
                    }
                    .navigationDestination(item: $openCommit) { commit in
                        WorkspaceCommitDiffView(commit: commit, actions: gitActions, extras: extras)
                    }
            }
            .task {
                await checkout.loadStatus()
                guard !Task.isCancelled else { return }
                if checkout.status?.hasRemote == true { await extras.loadPrStatus() }
                guard !Task.isCancelled else { return }
                // The panel may open long after `checkout.load()` ran; only subscribe when idle.
                if extras.diffPhase == .idle { await reloadDiff() }
                guard !Task.isCancelled else { return }
                if gitActions.supportsCommitsList { await gitActions.loadCommits() }
                await loadTimeline()
            }
            .onChange(of: compare) { _, _ in
                let previous = diffReload
                diffReload = Task {
                    await previous?.value
                    await reloadDiff()
                }
            }
            .paseoFeedback(.selection, trigger: compare)
        }
    }

    // MARK: Root list

    private var root: some View {
        // Derived once per diff snapshot, not once per body pass: the page also re-runs for git
        // status, PR polling and sheet state, none of which can change the file tree.
        let generation = extras.snapshotGeneration
        let tree = treeMemo.tree(generation: generation) { DiffFileTree(files: files) }
        let folderPaths = treeMemo.folderPaths
        let presentFolders = treeMemo.presentFolders
        // Reconcile at render: a folder that left the diff stops mattering, so it defaults to
        // expanded if it ever comes back.
        let rows = treeMemo.rows(
            generation: generation,
            collapsed: collapsedFolders.intersection(presentFolders), of: tree)
        return VStack(spacing: 0) {
            header
            ClaudeDivider()
            if let visibleError {
                errorBanner(visibleError)
            }
            if showsConflictBanner {
                ChangesConflictBanner(title: conflictTitle, conflictFiles: conflictFiles)
            }
            if let forgeIssue {
                ForgeSetupBanner(issue: forgeIssue, remoteHost: forgeRemoteHost)
                    .transition(.opacity)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    WorkspacePRSection(session: session, checkout: checkout)
                    summary
                    if files.isEmpty {
                        listPlaceholder
                    } else {
                        ForEach(rows) { row in
                            // One shape per row: the last divider is hidden, not left out.
                            VStack(spacing: 0) {
                                switch row {
                                case .folder(let folder):
                                    ChangesFolderRow(
                                        dirPath: folder.dirPath,
                                        displayName: folder.displayName,
                                        depth: folder.depth,
                                        collapsed: collapsedFolders.contains(folder.dirPath),
                                        additions: folder.additions,
                                        deletions: folder.deletions,
                                        cwd: checkout.cwd,
                                        onToggle: {
                                            toggleFolder(
                                                folder.dirPath, presentFolders: presentFolders)
                                        },
                                        onCollapse: {
                                            collapseFolder(
                                                folder.dirPath, presentFolders: presentFolders)
                                        })
                                case .file(let fileRow):
                                    ChangesFileRow(
                                        file: fileRow.file, cwd: checkout.cwd,
                                        // Only pending changes can be discarded; a file in the
                                        // Committed or All changes scope may carry commits.
                                        canDiscard: extras.capabilities.supportsDiscardChanges
                                            && compare == .uncommitted,
                                        depth: fileRow.depth,
                                        onOpen: { openFile = fileRow.file },
                                        onDiscard: { pendingDiscard = fileRow.file })
                                }
                                ClaudeDivider()
                                    .padding(.leading, DiffFileTree.dividerInset(depth: row.depth))
                                    .opacity(row.id == rows.last?.id ? 0 : 1)
                            }
                        }
                        .padding(.bottom, Space.md)
                    }
                    if gitActions.supportsCommitsList {
                        ChangesCommitsSection(gitActions: gitActions, baseRef: baseRef) { commit in
                            openCommit = commit
                        }
                    }
                }
            }
            .refreshable { await reload() }
            actionBar(folderPaths: folderPaths)
        }
        .background(Palette.panel)
        .foregroundStyle(Palette.ink)
        .sheet(isPresented: $showCommitSheet) {
            WorkspaceChangesCommitSheet(checkout: checkout) {
                Task { await reload() }
            }
        }
        .sheet(isPresented: $showBranchSwitcher) {
            WorkspaceBranchSwitcherSheet(
                extras: extras, currentBranch: currentBranch,
                onSwitched: { Task { await reload() } })
        }
        .sheet(isPresented: $showBaseBranchPicker) {
            WorkspaceBaseBranchSheet(
                extras: extras,
                session: session,
                workspaceId: checkout.workspaceId,
                onApplied: { Task { await reload() } })
        }
        .sheet(isPresented: $showCreatePRSheet) {
            WorkspaceCreatePRSheet(
                branch: branchLabel,
                baseRef: baseRef,
                wording: wording,
                title: $createPRTitle,
                prBody: $createPRBody,
                failure: createPRFailure,
                busy: gitActions.isCreatingPullRequest,
                onCancel: { showCreatePRSheet = false },
                onCreate: { Task { await performCreatePR() } })
        }
        .confirmationDialog(
            wording.mergeConfirmationTitle,
            item: $mergeCandidate,
            titleVisibility: .visible
        ) { method in
            Button(mergeLabel(method), role: .destructive) {
                Task { await performMergePullRequest(method) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { method in
            let number = extras.prBadge?.number.map { "#\($0)" } ?? ""
            let base = extras.prStatus?.baseRefName ?? checkout.prStatus?.baseRefName ?? baseRef ?? "base"
            Text(
                "This merges \(wording.confirmationObject) \(number) into \(base) using \(method.rawValue). This cannot be undone."
            )
        }
        .confirmationDialog(
            "Merge locally?",
            isPresented: $confirmMergeLocally,
            titleVisibility: .visible
        ) {
            Button("Merge locally", role: .destructive) {
                Task { await performMergeLocally() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(
                "This merges \(branchLabel) into \(baseRef ?? "the base branch") on your local checkout."
            )
        }
        .confirmationDialog(
            "Discard changes?",
            item: $pendingDiscard,
            titleVisibility: .visible
        ) { file in
            Button("Discard changes", role: .destructive) {
                performDiscard(file)
            }
            Button("Cancel", role: .cancel) {}
        } message: { file in
            // Upstream: workspace.fileActions.confirmRevert.message (en.ts:513).
            Text("Changes to \"\(file.path)\" will be permanently discarded.")
        }
    }

    // MARK: Review drafts

    /// The draft scope for the currently displayed diff.
    private var reviewKey: WorkspaceReviewDraftKey {
        WorkspaceReviewDraftKey(
            workspaceId: checkout.workspaceId,
            mode: compare.mode,
            baseRef: compare == .uncommitted ? "" : (baseRef ?? ""),
            ignoreWhitespace: hideWhitespace)
    }

    // MARK: Header (branch · ahead/behind · PR)

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "arrow.triangle.branch")
                    .font(.glyph(.regular, weight: .medium))
                    .foregroundStyle(Palette.secondaryInk)
                VStack(alignment: .leading, spacing: 2) {
                    ChangesBranchTitle(label: branchLabel, canSwitch: currentBranch != nil) {
                        showBranchSwitcher = true
                    }
                    HStack(spacing: Space.sm) {
                        if let aheadBehind = checkout.aheadBehind {
                            ChangesAheadBehind(aheadBehind: aheadBehind)
                        }
                        if let badge = extras.prBadge {
                            ChangesPRChip(badge: badge)
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            if baseRef != nil {
                ChangesCompareSwitch(compare: $compare, showsAll: showsAllChanges)
            }
            ChangesSendFeedbackBar(
                session: session, checkout: checkout, extras: extras, agentId: agentId,
                reviewKey: reviewKey, compare: compare, baseRef: baseRef)
        }
        .padding(.horizontal, Space.xl)
        .padding(.top, 14)
        .padding(.bottom, Space.md)
    }

    // MARK: Summary row

    private var summary: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(files.isEmpty ? "" : "^[\(files.count) file](inflect: true) changed")
                .font(.paseo(.footnote, weight: .medium))
                .foregroundStyle(Palette.secondaryInk)
            Spacer()
            if !files.isEmpty {
                DiffStat(added: extras.additions, removed: extras.deletions)
            }
        }
        .font(.paseo(.codeSmall))
        .foregroundStyle(Palette.secondaryInk)
        .padding(.horizontal, Space.xl)
        .padding(.top, Space.md)
        .padding(.bottom, Space.sm)
    }

    // MARK: List body states

    @ViewBuilder private var listPlaceholder: some View {
        switch extras.diffPhase {
        case .loading, .idle:
            LoadingState("Loading changes…")
                .frame(minHeight: 200)
        case .failed(let message):
            InlineBanner(
                .failure, title: message,
                action: ("Try again", { Task { await reloadDiff() } })
            )
            .padding(.horizontal, Space.xl)
            .padding(.top, Space.xl)
        case .ready:
            EmptyState(
                systemImage: "checkmark.circle",
                title: "No changes",
                message: emptySubtitle)
            .frame(minHeight: 200)
        }
    }

    private var emptySubtitle: String {
        switch compare {
        case .all:
            baseRef.map { "No differences against \($0)." }
                ?? "No differences against the base."
        case .uncommitted: "The working tree is clean."
        case .base:
            baseRef.map { "No committed differences against \($0)." }
                ?? "No committed differences against the base."
        }
    }

    // MARK: Action bar

    private enum PrimaryAction {
        case commit, push, createPR, viewPR
    }

    private var primaryAction: PrimaryAction {
        if checkout.isDirty { return .commit }
        if (checkout.aheadBehind?.ahead ?? 0) > 0 { return .push }
        if extras.prBadge == nil { return .createPR }
        return .viewPR
    }

    /// One quiet primary action, adapting: Commit when dirty, Push when ahead, Create PR when
    /// pushed with no PR open, View PR otherwise. The "…" menu holds the rest.
    private func actionBar(folderPaths: [String]) -> some View {
        VStack(spacing: 0) {
            ClaudeDivider()
            HStack(spacing: 10) {
                primaryButton
                moreMenu(folderPaths: folderPaths)
            }
            .padding(.horizontal, Space.xl)
            .padding(.top, 10)
            .padding(.bottom, Space.md)
        }
        .background(Palette.panel)
    }

    @ViewBuilder private var primaryButton: some View {
        switch primaryAction {
        case .commit:
            Button {
                showCommitSheet = true
            } label: {
                Text("Commit").frame(maxWidth: .infinity)
            }
            .buttonStyle(.paseoPrimary(isWorking: checkout.isCommitting))
            .accessibilityLabel("Commit changes")
        case .push:
            Button {
                // The style only blocks touches; assistive activation still reaches this action,
                // and `push()` has no re-entry guard of its own.
                guard !checkout.isPushing else { return }
                Task {
                    let pushed = await checkout.push()
                    if pushed {
                        Haptics.success()
                        showToast("Pushed")
                        await reload()
                    } else {
                        Haptics.failure()
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.up")
                        .font(.glyph(.small, weight: .semibold))
                    Text("Push")
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.paseoPrimary(isWorking: checkout.isPushing))
            .accessibilityLabel("Push")
        case .createPR:
            Button {
                prepareCreatePR()
            } label: {
                Text(wording.createLabel).frame(maxWidth: .infinity)
            }
            .buttonStyle(.paseoPrimary(isWorking: gitActions.isCreatingPullRequest))
            .accessibilityLabel(wording.createAccessibilityLabel)
        case .viewPR:
            Button {
                if let url = extras.prBadge.flatMap({ URL(string: $0.url) }),
                    !(extras.prBadge?.url.isEmpty ?? true)
                {
                    openURL(url)
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.up.right.square")
                        .font(.glyph(.small, weight: .semibold))
                    Text(wording.viewLabel)
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.paseoPrimary())
            .accessibilityLabel(wording.viewAccessibilityLabel)
        }
    }

    /// The "…" menu: Pull, Update from <base>, Merge PR (squash/merge/rebase with confirmation),
    /// and the forge's auto-merge actions when the host supports them, plus the file tree's
    /// expand/collapse-all folders items. Disabled items carry a one-line reason.
    private func moreMenu(folderPaths: [String]) -> some View {
        Menu {
            Section("Diff options") {
                // Upstream: workspace.git.diff.split ("Side-by-side diff") in the layout dropdown.
                Toggle("Side-by-side diff", isOn: $splitLayout).tint(Palette.toggleTint)
                // Upstream: packages/app/src/git/diff-pane.tsx:842-844; en.ts:983 ("Hide whitespace").
                Toggle("Hide whitespace", isOn: $hideWhitespace).tint(Palette.toggleTint)
                Toggle("Wrap long lines", isOn: $wrapLongLines).tint(Palette.toggleTint)
                Button(collapseAllHunks ? "Expand all files" : "Collapse all files") {
                    collapseAllHunks.toggle()
                }
                if !folderPaths.isEmpty {
                    // Separate from "all files": this folds the tree, not the diff bodies.
                    Button(
                        allFoldersCollapsed(folderPaths)
                            ? "Expand all folders" : "Collapse all folders"
                    ) {
                        toggleAllFolders(folderPaths)
                    }
                }
            }
            gitMenuItem("Pull", reason: pullReason) {
                Task { await performPull() }
            }
            gitMenuItem("Pull and push", reason: pullAndPushReason) {
                Task { await performPullAndPush() }
            }
            gitMenuItem(updateBaseTitle, reason: baseRef == nil ? "no base branch" : nil) {
                Task { await performMergeFromBase() }
            }
            gitMenuItem("Merge locally", reason: mergeLocallyReason) {
                confirmMergeLocally = true
            }
            mergePRMenu
            if gitActions.supportsAutoMerge {
                autoMergeSection
            }
        } label: {
            Label("More git actions", systemImage: "ellipsis")
                .labelStyle(.iconOnly)
                .font(.glyph(.regular, weight: .medium))
                .foregroundStyle(Palette.ink)
                .frame(width: 46, height: 46)
                .background(Palette.chip, in: .circle)
        }
    }

    private func gitMenuItem(
        _ title: String, reason: String?,
        action: @escaping () -> Void
    ) -> some View {
        Button(reason.map { "\(title) — \($0)" } ?? title, action: action)
            .disabled(reason != nil)
    }

    private var pullReason: String? {
        checkout.status?.hasRemote == true ? nil : "no remote"
    }

    /// Pull and push needs both incoming and outgoing changes, so neither half is a no-op.
    /// Upstream: policy.ts getPullAndPushUnavailableMessage.
    private var pullAndPushReason: String? {
        guard checkout.status?.hasRemote == true else {
            return "branch is not connected to a remote yet"
        }
        guard !checkout.isDirty else { return "commit or stash local changes first" }
        // Upstream reads only the origin counts (`policy.ts:getPullAndPushUnavailableMessage`);
        // a nil `behindOfOrigin` is "no incoming changes", never the summary ahead/behind.
        let ahead = checkout.status?.aheadOfOrigin ?? 0
        guard let behind = checkout.status?.behindOfOrigin else {
            return "no incoming changes to pull"
        }
        if ahead == 0 && behind == 0 { return "branch is already in sync" }
        if behind == 0 { return "no incoming changes to pull first" }
        if ahead == 0 { return "nothing new to send after pulling" }
        return nil
    }

    private var updateBaseTitle: String {
        baseRef.map { "Update from \($0)" } ?? "Update from base"
    }

    /// "Merge locally" merges this branch into the local base. Upstream's guard copy
    /// (policy.ts `getMergeBranchUnavailableMessage`): no base branch, uncommitted changes, or
    /// nothing ahead to merge. Also refused when the branch is the base, or the base is a remote
    /// other than origin (`canMergeIntoLocalBase`).
    private var mergeLocallyReason: String? {
        guard let baseRef else { return "no base branch" }
        guard let current = currentBranch else { return "no branch checked out" }
        guard WorkspaceGitActions.canMergeIntoLocalBase(currentBranch: current, baseRef: baseRef)
        else { return "this is the base branch" }
        if checkout.isDirty { return "commit or stash local changes first" }
        if (checkout.aheadBehind?.ahead ?? 0) == 0 { return "nothing new to merge yet" }
        return nil
    }

    private var canMergePR: Bool {
        guard let badge = extras.prBadge else { return false }
        return badge.isOpen && !badge.isMerged
    }

    @ViewBuilder private var mergePRMenu: some View {
        if !canMergePR {
            Button {} label: {
                Text(wording.noOpenChangeRequestLabel)
            }
            .disabled(true)
        } else {
            Menu(wording.mergeLabel) {
                Button(mergeLabel(.squash)) { mergeCandidate = .squash }
                Button(mergeLabel(.merge)) { mergeCandidate = .merge }
                Button(mergeLabel(.rebase)) { mergeCandidate = .rebase }
            }
        }
    }

    @ViewBuilder private var autoMergeSection: some View {
        let availability = autoMergeAvailability
        if availability.isEnabled {
            // Upstream's disarm action is labelled with the state it leaves behind, and is
            // disabled when the account may not disable it (`policy.ts:563-575`).
            gitMenuItem(
                "Auto-merge enabled",
                reason: availability.canDisable ? nil : "this account can't disable auto-merge"
            ) {
                setAutoMerge(enabled: false)
            }
        } else if !availability.allowedMethods.isEmpty {
            // Upstream surfaces one enable action per merge method the forge permits.
            ForEach(availability.allowedMethods, id: \.self) { method in
                gitMenuItem(
                    "Auto merge (\(method.rawValue))",
                    reason: autoMergeUnavailableReason(availability)
                ) {
                    setAutoMerge(enabled: true, method: method)
                }
            }
        }
    }

    private var autoMergeAvailability: AutoMergeAvailability {
        AutoMergeAvailability(status: extras.prStatus ?? checkout.prStatus)
    }

    /// Why arming auto-merge is unavailable, following upstream's guards. Nil when it can run.
    private func autoMergeUnavailableReason(_ availability: AutoMergeAvailability) -> String? {
        if availability.canEnable { return nil }
        guard let badge = extras.prBadge else { return "no open \(wording.abbreviation)" }
        if !badge.isOpen || badge.isMerged { return "no open \(wording.abbreviation)" }
        if badge.isDraft { return "the \(wording.abbreviation) is a draft" }
        if badge.mergeable == .conflicting { return "the \(wording.abbreviation) has conflicts" }
        if !availability.hasFacts { return "auto-merge is unavailable for this forge" }
        if availability.isBlockedByQueue { return "the merge queue is blocking auto-merge" }
        return "auto-merge is not available for this \(wording.abbreviation)"
    }

    private func setAutoMerge(enabled: Bool, method: PullRequestMergeMethod? = nil) {
        Task {
            let ok = await gitActions.setAutoMerge(
                enabled: enabled, method: enabled ? method : nil)
            if ok {
                Haptics.success()
                showToast(enabled ? "Auto-merge enabled" : "Auto-merge disabled")
                await reload()
            } else {
                Haptics.failure()
            }
        }
    }

    // MARK: Forge setup callout

    private var forgeIssue: ForgeSetupIssue? {
        // The auth state rides the payload, not the PR: with the CLI missing there is no PR. The
        // payload's forge is the same fact, so a non-GitHub host still names its own CLI.
        ForgeSetupIssue.resolve(
            forge: extras.prForge ?? checkout.prForge,
            providersSupported: session.serverInfo?.hasFeature("forgeProviders") == true,
            authState: extras.prAuthState ?? checkout.prAuthState)
    }

    /// The remote's hostname for a forge whose sign-in command targets it (`glab auth login
    /// --hostname` on self-hosted GitLab).
    private var forgeRemoteHost: String? {
        checkout.status?.remoteUrl.flatMap(ForgeSetupIssue.host(ofRemote:))
    }

    // MARK: Merge conflict banner

    private var conflictFiles: [String] {
        guard showsConflictBanner else { return [] }
        return files.map(\.path)
    }

    private var showsConflictBanner: Bool {
        if gitActions.lastFailure?.code == .mergeConflict { return true }
        return extras.prBadge?.mergeable == .conflicting
    }

    private var conflictTitle: String {
        if gitActions.lastFailure?.code == .mergeConflict {
            let count = conflictFiles.count
            return count > 0
                ? String(
                    AttributedString(
                        localized: "Merge conflict in ^[\(count) file](inflect: true)",
                        bundle: #bundle
                    ).characters)
                : "Merge conflict"
        }
        return "Conflicts with \(baseRef ?? "the base branch")"
    }

    private func performPull() async {
        let ok = await gitActions.pull()
        if ok {
            Haptics.success()
            showToast("Pulled")
            await reload()
        } else {
            Haptics.failure()
            await reload()
        }
    }

    private func performPullAndPush() async {
        let ok = await gitActions.pullAndPush()
        if ok {
            Haptics.success()
            showToast("Pulled and pushed")
        } else {
            Haptics.failure()
        }
        await reload()
    }

    private func performMergeFromBase() async {
        let ok = await gitActions.mergeFromBase()
        if ok {
            Haptics.success()
            showToast("Updated from \(baseRef ?? "base")")
        } else {
            Haptics.failure()
        }
        await reload()
    }

    private func performMergeLocally() async {
        let ok = await gitActions.mergeBranch(baseRef: baseRef)
        if ok {
            Haptics.success()
            showToast("Merged")
        } else {
            Haptics.failure()
        }
        await reload()
    }

    private func performMergePullRequest(_ method: PullRequestMergeMethod) async {
        let badge = extras.prBadge
        let ok = await gitActions.mergePullRequest(method: method)
        if ok {
            Haptics.success()
            showToast("Merged \(badge?.number.map { "#\($0)" } ?? "")".trimmingCharacters(in: .whitespaces))
        } else {
            Haptics.failure()
        }
        await reload()
    }

    private func prepareCreatePR() {
        let branch = branchLabel
        let lastSubject = gitActions.commits.first?.subject
        createPRTitle = lastSubject ?? "Changes on \(branch)"
        createPRBody = "Changes from \(branch)"
        createPRFailure = nil
        showCreatePRSheet = true
    }

    private func performCreatePR() async {
        let result = await gitActions.createPullRequest(
            title: createPRTitle, body: createPRBody, baseRef: nil)
        guard let result else {
            createPRFailure = gitActions.actionError ?? "The \(wording.noun) could not be opened."
            return
        }
        showCreatePRSheet = false
        if let url = URL(string: result.url) {
            openURL(url)
        }
        Haptics.success()
        showToast("\(wording.createdToast) \(result.number.map { "#\($0)" } ?? "")".trimmingCharacters(in: .whitespaces))
        await reload()
    }

    private func errorBanner(_ message: String) -> some View {
        InlineBanner(
            .failure, title: message,
            onDismiss: { dismissedError = message })
        .padding(.horizontal, Space.lg)
        .padding(.vertical, Space.xs)
    }

    // MARK: Actions

    /// Reloads status, PR badge, the diff and the commits list for the current compare selection.
    private func reload() async {
        await checkout.loadStatus()
        if checkout.status?.hasRemote == true { await extras.loadPrStatus() }
        await reloadDiff()
        if gitActions.supportsCommitsList { await gitActions.loadCommits() }
        await loadTimeline()
    }

    private func loadTimeline() async {
        guard let status = extras.prStatus ?? checkout.prStatus,
            let number = status.number,
            let owner = status.repoOwner, let repo = status.repoName
        else { return }
        await timeline.load(prNumber: number, repoOwner: owner, repoName: repo)
    }

    private func reloadDiff() async {
        switch compare {
        case .uncommitted:
            await extras.loadWorkingDiff()
        case .all:
            // The whole branch against its base: merge base to working tree, untracked included.
            guard let base = baseRef else { return }
            await extras.loadDiff(compare: .againstBase(cwd: extras.cwd, baseRef: base))
        case .base:
            // Committed changes only: merge base to HEAD. `legacyCompare` maps this to
            // `mode: base`, so old daemons get the same view.
            guard let base = baseRef else { return }
            await extras.loadDiff(
                compare: DiffCompare(
                    cwd: extras.cwd, base: .rev(base), head: .rev("HEAD"), mergeBase: true))
        }
    }

    private func performDiscard(_ file: ParsedDiffFile) {
        Task {
            let discarded = await extras.discard(paths: [file.path])
            if discarded {
                Haptics.light()
                showToast("Discarded \(file.path)")
            } else {
                Haptics.failure()
            }
        }
    }

    private func showToast(_ message: String) {
        toast?.show(message)
    }

    /// Upstream's merge labels (`en.ts` mergePr.* and mergePr.*_mr).
    private func mergeLabel(_ method: PullRequestMergeMethod) -> String {
        wording.mergeMethodLabel(method)
    }

    // MARK: Folder tree

    private func toggleFolder(_ dirPath: String, presentFolders: Set<String>) {
        var next = collapsedFolders.intersection(presentFolders)
        if next.contains(dirPath) {
            next.remove(dirPath)
        } else {
            next.insert(dirPath)
        }
        collapsedFolders = next
        persistCollapsedFolders()
    }

    /// Folds a folder together with every folder beneath it (upstream's folder-row menu).
    private func collapseFolder(_ dirPath: String, presentFolders: Set<String>) {
        let prefix = dirPath + "/"
        var next = collapsedFolders.intersection(presentFolders)
        for path in presentFolders where path == dirPath || path.hasPrefix(prefix) {
            next.insert(path)
        }
        collapsedFolders = next
        persistCollapsedFolders()
    }

    private func allFoldersCollapsed(_ folderPaths: [String]) -> Bool {
        let all = Set(folderPaths)
        guard !all.isEmpty else { return false }
        return all.isSubset(of: collapsedFolders)
    }

    private func toggleAllFolders(_ folderPaths: [String]) {
        collapsedFolders = allFoldersCollapsed(folderPaths) ? [] : Set(folderPaths)
        persistCollapsedFolders()
    }

    private static func collapsedFoldersKey(workspaceId: String) -> String {
        "paseo.diff.collapsedFolders.\(workspaceId)"
    }

    private static func readCollapsedFolders(workspaceId: String) -> Set<String> {
        guard
            let data = UserDefaults.standard.data(
                forKey: collapsedFoldersKey(workspaceId: workspaceId)),
            let paths = try? JSONDecoder().decode([String].self, from: data)
        else { return [] }
        return Set(paths)
    }

    private func persistCollapsedFolders() {
        guard let data = try? JSONEncoder().encode(collapsedFolders.sorted()) else { return }
        UserDefaults.standard.set(
            data, forKey: Self.collapsedFoldersKey(workspaceId: checkout.workspaceId))
    }

    // MARK: Not a git repository

    private var notGitState: some View {
        EmptyState(
            systemImage: "tray",
            title: "Not a git repository",
            message: "Changes and commits aren't available for this workspace."
        )
        .background(Palette.panel)
    }
}
#endif

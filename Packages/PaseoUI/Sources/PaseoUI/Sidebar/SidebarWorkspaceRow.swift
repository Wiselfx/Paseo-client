#if canImport(UIKit)
import PaseoStore
import SwiftUI
import UIKit

/// A workspace row of the directory. `Equatable` on the model only (R-2), applied with `.equatable()`.
struct SidebarWorkspaceRow: View, Equatable {
    let model: SidebarRowModel
    let actions: SidebarRowActions
    /// The muted trailing spinner appears after a beat, so a fast local check never flashes
    /// (upstream 16b4c0b25c, following 7454db9b0d).
    @State private var showsArchiveSpinner = false

    nonisolated static func == (left: Self, right: Self) -> Bool { left.model == right.model }

    var body: some View {
        // Select mode turns the context menu off (upstream disables it too): a press must only
        // toggle the check, never open the menu or navigate.
        if model.isSelectionMode {
            row
        } else {
            row.contextMenu { rowMenu }
        }
    }

    /// The row's press: opens the workspace normally, toggles the check while selecting.
    private var row: some View {
        let workspace = model.workspace
        let highlighted = model.isSelectionMode ? model.bulkSelected : model.selected
        return Button {
            if model.isSelectionMode {
                actions.toggleSelection(workspace)
            } else {
                actions.open(workspace, firstAgentId: model.firstAgentId)
            }
        } label: {
            HStack(spacing: 8) {
                // The leading status stays put while archiving; only the content dims.
                Group {
                    if model.isSelectionMode {
                        Image(systemName: model.bulkSelected ? "checkmark.circle.fill" : "circle")
                            .font(.glyph(.small, weight: .semibold))
                            .foregroundStyle(
                                model.bulkSelected ? Palette.selection : Palette.tertiaryInk
                            )
                            .accessibilityHidden(true)
                    } else {
                        StatusDot(model.statusKind)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(model.title)
                            .font(.paseo(.callout, weight: .medium))
                            .lineLimit(1)
                            .truncationMode(.tail)
                        SidebarRowMetaLine(model: model)
                    }
                }
                .opacity(model.isArchivePending ? 0.55 : 1)
                Spacer(minLength: 0)
                if showsArchiveSpinner {
                    ProgressView()
                        .controlSize(.mini)
                        .tint(Palette.secondaryInk)
                        .accessibilityHidden(true)
                }
                if model.attention {
                    StatusDot(.unread)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .contentShape(.rect)
            .background(highlighted ? Palette.chip : Color.clear, in: .rect(cornerRadius: Radius.sm))
        }
        .buttonStyle(.plain)
        .disabled(model.isArchivePending)
        .task(id: model.isArchivePending) {
            if model.isArchivePending {
                try? await Task.sleep(for: .milliseconds(150))
                guard !Task.isCancelled else { return }
                showsArchiveSpinner = true
            } else {
                showsArchiveSpinner = false
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(spokenValue)
        .accessibilityAddTraits(highlighted ? .isSelected : [])
    }

    @ViewBuilder
    private var rowMenu: some View {
        let workspace = model.workspace
        // PLAN §RH order: open-variants, edit verbs, copy, hide, then the destructive verb.
        // While a turn runs, its Stop action comes first so it is one tap away.
        if !model.runningAgentIds.isEmpty {
            Button(
                model.runningAgentIds.count == 1 ? "Stop agent" : "Stop agents",
                systemImage: "stop.circle"
            ) {
                actions.stopAgents(model.runningAgentIds)
            }
        }
        Button("New session", systemImage: "plus") { actions.newSession(workspace) }
        Button("Rename…", systemImage: "pencil") { actions.rename(workspace) }
        if model.supportsPinning {
            Button(
                workspace.isPinned ? "Unpin" : "Pin to top",
                systemImage: workspace.isPinned ? "pin.slash" : "pin"
            ) {
                actions.togglePinned(workspace)
            }
        }
        Button(
            model.manuallyUnread ? "Clear unread mark" : "Mark as unread",
            systemImage: model.manuallyUnread ? "checkmark.circle" : "circle"
        ) {
            actions.toggleUnread(workspace)
        }
        if model.supportsLabels {
            Menu("Labels", systemImage: "tag") {
                SidebarRowLabelsMenu(model: model, actions: actions)
            }
        }
        Button("Copy path", systemImage: "doc.on.doc") { actions.copyPath(workspace) }
        if let branch = workspace.branch {
            Button("Copy branch name", systemImage: "doc.on.doc") { actions.copyBranch(branch) }
        }
        Button(
            model.hidden ? "Unhide" : "Hide",
            systemImage: model.hidden ? "eye" : "eye.slash"
        ) {
            actions.toggleHidden(workspace)
        }
        Button("Select", systemImage: "checkmark.circle") { actions.select(workspace) }
        Divider()
        Button("Archive", systemImage: "archivebox", role: .destructive) {
            actions.archive(workspace)
        }
    }

    /// What the row's dot and PR badge say with color alone: the aggregate status, the unread or
    /// attention flag, and the pull request's state. The dot is hidden from VoiceOver.
    private var spokenValue: String {
        let flag: String? =
            model.manuallyUnread
            ? String(localized: "Manually marked unread", bundle: #bundle)
            : (model.attention ? String(localized: "Needs attention", bundle: #bundle) : nil)
        let archiving = model.isArchivePending ? String(localized: "Archiving", bundle: #bundle) : nil
        return [
            statusSpokenName, flag, pullRequestSpokenState, checkSpokenState, serviceSpokenState,
            archiving,
        ].compactMap { $0 }.formatted()
    }

    private var statusSpokenName: String? {
        switch model.statusKind {
        case .running: String(localized: "Running", bundle: #bundle)
        case .attention: String(localized: "Needs input", bundle: #bundle)
        case .failed: String(localized: "Failed", bundle: #bundle)
        case .unread: String(localized: "Unread", bundle: #bundle)
        case .idle: nil
        }
    }

    /// The CI state the meta line now shows, so the row's single VoiceOver value stays complete.
    private var checkSpokenState: String? {
        guard let state = model.checkSummary?.state else { return nil }
        switch state {
        case .passed: return String(localized: "Checks passed", bundle: #bundle)
        case .failed: return String(localized: "Checks failed", bundle: #bundle)
        case .running: return String(localized: "Checks running", bundle: #bundle)
        }
    }

    /// The named service on the meta line, matching `SidebarServiceBadge`'s accessible name.
    private var serviceSpokenState: String? {
        guard let service = model.serviceSummary else { return nil }
        return service.unhealthy
            ? String(localized: "Service \(service.name) unhealthy", bundle: #bundle)
            : String(localized: "Service \(service.name) running", bundle: #bundle)
    }

    /// Mirrors `SidebarRowMetaLine.pullRequestTint`, which is the badge's only state cue; nil when the badge is off.
    private var pullRequestSpokenState: String? {
        guard model.showPRBadge, let pullRequest = model.workspace.githubRuntime?.pullRequest,
            pullRequest.number != nil
        else { return nil }
        if pullRequest.isMerged { return String(localized: "Pull request merged", bundle: #bundle) }
        if pullRequest.isDraft == true {
            return String(localized: "Pull request draft", bundle: #bundle)
        }
        switch pullRequest.state.lowercased() {
        case "open": return String(localized: "Pull request open", bundle: #bundle)
        case "closed": return String(localized: "Pull request closed", bundle: #bundle)
        default: return nil
        }
    }
}
extension PaseoSidebar {
    func workspaceRow(
        _ workspace: WorkspaceDescriptor, derivations: SidebarDerivations
    ) -> some View {
        SidebarWorkspaceRow(
            model: rowModel(workspace, derivations: derivations), actions: derivations.actions
        )
        .equatable()
    }

    /// The row's values, read once per realized row in the directory pass.
    func rowModel(
        _ workspace: WorkspaceDescriptor, derivations: SidebarDerivations
    ) -> SidebarRowModel {
        let rowAgents = agents(in: workspace, derivations: derivations)
        let manuallyUnread = isManuallyUnread(workspace)
        let dots = scriptDots(workspace)
        return SidebarRowModel(
            workspace: workspace,
            title: sidebarPrimaryTitle(workspace),
            statusKind: workspaceStatusKind(workspace, agents: rowAgents),
            selected: rowAgents.contains { $0.id == selectedAgentId },
            isSelectionMode: selection.isActive,
            bulkSelected: selection.isSelected(workspace.id),
            attention: rowAgents.contains { $0.requiresAttention == true } || manuallyUnread,
            manuallyUnread: manuallyUnread,
            hidden: isHiddenFromSidebar(workspace),
            firstAgentId: rowAgents.first?.id,
            isArchivePending: archive.pendingConfirmationIds.contains(workspace.id),
            runningAgentIds: rowAgents.filter { $0.activeTurn != nil || $0.status == .running }
                .map(\.id),
            branchText: workspace.branch ?? workspaceKindLabel(workspace),
            projectName: sidebarGrouping == .status ? workspaceProjectName(workspace) : nil,
            ageText: derivations.activityDates[workspace.id].map {
                relativeAge($0, now: derivations.now)
            },
            showBranch: showBranch,
            showDiffStats: showDiffStats,
            showPRBadge: showPRBadge,
            checkSummary: sidebarChecksDisplay == .hidden
                ? nil
                : SidebarCheckSummary.select(workspace.githubRuntime?.pullRequest),
            showCheckLabel: sidebarChecksDisplay == .iconAndText,
            serviceSummary: showServices
                ? SidebarServiceSummary.select(metaScripts(workspace))
                : nil,
            labelDefinitions: labelDefinitions(for: workspace, catalog: derivations.labelCatalog),
            scriptDots: dots,
            scriptDotsLabel: dots.isEmpty ? "" : scriptDotsLabel(workspace, count: dots.count),
            supportsPinning: derivations.supportsPinning,
            supportsLabels: derivations.supportsLabels,
            labelCatalog: derivations.labelCatalog)
    }

    /// The workspace's scripts from the live terminals store when it has them, else the pushed
    /// descriptor payload (the store is empty until its snapshot arrives).
    func metaScripts(_ workspace: WorkspaceDescriptor) -> [WorkspaceScript] {
        let storeScripts = session.terminals.scripts(in: workspace.id)
        return storeScripts.isEmpty ? workspace.scripts : storeScripts
    }

    /// One dot per script in trouble: green running, red when it exited non-zero.
    func scriptDots(_ workspace: WorkspaceDescriptor) -> [SidebarScriptDot] {
        let scripts = metaScripts(workspace)
        var dots: [SidebarScriptDot] = []
        for script in scripts {
            if script.lifecycle == .running {
                dots.append(.running)
            } else if let code = script.exitCode, code != 0 {
                dots.append(.failed)
            }
        }
        return Array(dots.prefix(3))
    }

    func scriptDotsLabel(_ workspace: WorkspaceDescriptor, count: Int) -> String {
        let scripts = metaScripts(workspace)
        let running = scripts.count(where: { $0.lifecycle == .running })
        let crashed = scripts.count(where: { $0.lifecycle != .running && ($0.exitCode ?? 0) != 0 })
        var parts: [String] = []
        if running > 0 { parts.append("\(running) running") }
        if crashed > 0 { parts.append("\(crashed) exited") }
        return "Scripts: " + (parts.isEmpty ? "\(count)" : parts.formatted())
    }

    func agents(
        in workspace: WorkspaceDescriptor, derivations: SidebarDerivations
    ) -> [AgentSnapshot] {
        derivations.agentsByWorkspace[workspace.id] ?? []
    }

    /// The row's primary label per the title-source preference (SA6), mirroring upstream
    /// `resolveSidebarWorkspacePrimaryLabel`: the workspace title/name in title mode, the branch
    /// (falling back to the name) in branch mode. The workspace's `name` already carries any
    /// title override, so a nil `title` is not a reason to fall back to the branch here.
    func sidebarPrimaryTitle(_ workspace: WorkspaceDescriptor) -> String {
        let name = workspace.name.trimmingCharacters(in: .whitespacesAndNewlines)
        switch sidebarTitleSource {
        case .title:
            if let title = workspace.title?.trimmingCharacters(in: .whitespacesAndNewlines),
                !title.isEmpty
            {
                return title
            }
            return name.isEmpty ? workspaceTitle(workspace) : workspace.name
        case .branch:
            if let branch = workspace.branch, !branch.isEmpty { return branch }
            return name.isEmpty ? workspaceTitle(workspace) : workspace.name
        }
    }

    /// One line: the workspace title, or the branch when there is no title. Kept for the
    /// name-defined sorts and status grouping, which order by the workspace's own name rather
    /// than by what the title-source preference currently draws.
    func workspaceTitle(_ workspace: WorkspaceDescriptor) -> String {
        if let title = workspace.title,
            !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        {
            return title
        }
        return workspace.branch ?? workspace.name
    }

    /// "now", "5m", "3h", "2d", "4mo" — compact ages for the meta line.
    func relativeAge(_ date: Date, now: Date = Date()) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(date)))
        if seconds < 60 { return "now" }
        let minutes = seconds / 60
        if minutes < 60 { return "\(minutes)m" }
        let hours = minutes / 60
        if hours < 24 { return "\(hours)h" }
        let days = hours / 24
        if days < 30 { return "\(days)d" }
        return "\(days / 30)mo"
    }

    /// Leading dot aggregated from the workspace's agents: a pending permission → needs input,
    /// unread error → failed, running → working, finished-but-unseen → unread. Falls back to the
    /// workspace's own status bucket when no agent outranks it.
    ///
    /// Pending requests count even when the daemon has not (or no longer) flagged the agent as
    /// unread: upstream `deriveAgentStateBucket` reads `pendingPermissionCount > 0` or the raw
    /// `attentionReason === "permission"` before anything else.
    func workspaceStatusKind(
        _ workspace: WorkspaceDescriptor, agents: [AgentSnapshot]
    ) -> StatusDot.State {
        if agents.contains(where: {
            !$0.pendingPermissions.isEmpty || $0.attentionReason == "permission"
        }) {
            return .attention
        }
        if agents.contains(where: { $0.attention == .error || $0.status == .error }) { return .failed }
        if agents.contains(where: { $0.status == .running }) { return .running }
        if agents.contains(where: { $0.attention == .finished }) { return .unread }
        return statusState(workspace.status)
    }

    /// A finished workspace is no longer a green dot (UX-SPEC §0.1 keeps green for diff
    /// counts), so `.done` reads as the quiet dot. The daemon's `attention` bucket is upstream's
    /// "ready to review", not a permission read, so it shares the unread dot with a finished agent.
    func statusState(_ status: WorkspaceStatusBucket) -> StatusDot.State {
        switch status {
        case .needsInput: .attention
        case .attention: .unread
        case .failed: .failed
        case .running: .running
        case .done, .unknown: .idle
        }
    }

    func workspaceKindLabel(_ workspace: WorkspaceDescriptor) -> String {
        switch workspace.workspaceKind {
        case .worktree: "Worktree"
        case .checkout, .localCheckout: "Checkout"
        case .directory: "Project root"
        case .unknown: "Workspace"
        }
    }
}
#endif

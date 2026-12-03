#if canImport(UIKit)
import Foundation
import Observation
import PaseoProtocol
import PaseoStore

/// A draft composer's autocomplete state: the slash commands for the picks it would create an
/// agent with, and the workspace file index its @-mentions search.
///
/// Upstream runs these as React Query hooks keyed by the draft config and cwd
/// (`hooks/use-agent-autocomplete.ts`); here they are plain tasks owned by the draft's composer,
/// so closing the draft drops them.
@MainActor @Observable
final class DraftMenus {
    private(set) var phase: SlashCommandPhase = .idle
    private(set) var commands: [AgentSlashCommand] = []
    private(set) var commandError: String?
    /// Whether an open command menu has waited long enough to show its loading row. Commands that
    /// arrive sooner paint the list as the first frame, so the menu never flashes a spinner
    /// (`use-agent-autocomplete.ts:442-451`).
    private(set) var loadingRevealed = false
    private(set) var mentionIndex = MentionIndex()
    private(set) var mentionMatches: [MentionIndexRow] = []
    private(set) var recentMentions: [String] = []

    /// The config the current `commands` belong to. A draft whose picks change asks again, which
    /// is upstream's query key (provider/cwd/mode/model/thinking).
    private var loadedTarget: DraftCommandTarget?
    private var commandTask: Task<Void, Never>?
    private var revealTask: Task<Void, Never>?
    private var mentionDebounce: Task<Void, Never>?
    private var indexedWorkspaceId: String?
    /// One file walk at a time: a second query that lands mid-build must not start another.
    private var isBuildingIndex = false

    // MARK: Slash

    /// How long the command menu waits for commands before it opens on a loading row.
    private static let loadingRevealDelay = Duration.milliseconds(300)

    /// The menu opened or closed. Closed resets the reveal, so the next open starts its wait over;
    /// an open menu that is still loading keeps showing its row after a config change.
    func setMenuOpen(_ isOpen: Bool) {
        revealTask?.cancel()
        guard isOpen else {
            loadingRevealed = false
            return
        }
        revealTask = Task { [weak self] in
            try? await Task.sleep(for: DraftMenus.loadingRevealDelay)
            guard !Task.isCancelled else { return }
            self?.loadingRevealed = true
        }
    }

    /// The row the command menu shows when it has nothing to list. Upstream asks for the missing
    /// choice instead of drawing an empty list (`use-agent-autocomplete.ts:481-494`).
    func emptyMessage(for target: DraftCommandTarget) -> String {
        switch target {
        case .needsProject: "Choose a project to see commands"
        case .needsProvider: "Select a model to see commands"
        case .ready: "No commands found"
        }
    }

    /// Loads the commands this draft would have. An incomplete draft lists none and says which
    /// pick is missing; a complete one asks the daemon by draft config, not by a draft key.
    func loadCommands(target: DraftCommandTarget, session: HostSession, draftId: String) {
        // A failed load keeps the menu on its error row. Reopening asks again instead of leaving
        // the same config permanently broken (upstream retries and offers a Retry action).
        guard target != loadedTarget || commandError != nil else { return }
        loadedTarget = target
        guard case .ready(let config) = target else {
            commands = []
            commandError = nil
            phase = .ready
            return
        }
        commands = []
        commandError = nil
        phase = .loading
        // A config change supersedes the request still in flight.
        commandTask?.cancel()
        commandTask = Task { [weak self] in
            let loaded = await session.hostSettings.loadCommands(for: draftId, draft: config)
            // A newer config was asked for while this request ran: its answer owns the menu.
            guard let self, self.loadedTarget == target else { return }
            self.commands = loaded
            self.commandError = session.hostSettings.commandError(for: draftId)
            self.phase = .ready
        }
    }

    // MARK: Mentions

    /// The mention popover's debounce, driven by the composer's text. Same 150 ms and recent-first
    /// ranking as the conversation's (`ChatController.handleMentionQuery`).
    func handleMentionQuery(_ query: String?, session: HostSession, workspaceId: String?) {
        mentionDebounce?.cancel()
        // A draft can move to another workspace while its composer lives on, and the index holds
        // the old workspace's paths. Reset before the query guard so even an empty query drops
        // them, and so the next query rebuilds instead of filtering stale rows.
        if indexedWorkspaceId != workspaceId {
            indexedWorkspaceId = workspaceId
            mentionIndex = MentionIndex()
            mentionMatches = []
        }
        guard let query, !query.isEmpty else {
            mentionMatches = []
            return
        }
        let needsIndex = mentionIndex.rows.isEmpty
        mentionDebounce = Task { [weak self] in
            guard let self else { return }
            // Re-read inside the task: a previous query's build may have finished since this
            // query was scheduled, and the index is not built twice.
            if needsIndex { await self.buildIndex(session: session, workspaceId: workspaceId) }
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            self.mentionMatches = self.mentionIndex.matches(
                query: query, recent: self.recentMentions)
        }
    }

    /// Builds the file index once per workspace. The walk runs on a scratch copy, so the Files
    /// panel never moves (`MentionIndex.build`).
    private func buildIndex(session: HostSession, workspaceId: String?) async {
        guard let workspaceId else { return }
        // A task scheduled before a workspace change can start after the reset in
        // `handleMentionQuery`; it must not build the old workspace into the new index.
        guard indexedWorkspaceId == workspaceId else { return }
        guard !isBuildingIndex, mentionIndex.rows.isEmpty else { return }
        guard let workspace = session.workspaceDirectory.workspace(id: workspaceId) else { return }
        isBuildingIndex = true
        defer { isBuildingIndex = false }
        await mentionIndex.build(using: session.checkout(for: workspace).files)
    }

    /// Files insert and join the recents; folders drill in and keep the popover open. Same as the
    /// conversation's `ChatController.handleMentionPick` / `replaceMentionToken`.
    func handleMentionPick(_ row: MentionIndexRow, draft: DraftSession) {
        Haptics.selection()
        if row.isDirectory {
            // Drill in: keep the popover open and the token filtering by path.
            replaceMentionToken(in: draft, with: row.path + "/")
        } else {
            // Quote the path and drop the `@`, exactly as a conversation's pick does: a path
            // with spaces must stay one token in the sent prompt.
            replaceMentionToken(
                in: draft, with: ChatMentions.quotedPath(row.path) + " ", keepingAt: false)
            recentMentions.removeAll { $0 == row.path }
            recentMentions.insert(row.path, at: 0)
            if recentMentions.count > 8 { recentMentions.removeLast() }
        }
    }

    private func replaceMentionToken(
        in draft: DraftSession, with replacement: String, keepingAt: Bool = true
    ) {
        let text = draft.text
        guard let at = text.lastIndex(of: "@") else { return }
        draft.text = String(text[..<at]) + (keepingAt ? "@" : "") + replacement
    }
}
#endif

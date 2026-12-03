#if canImport(UIKit)
import Observation
import PaseoStore
import SwiftUI
import UIKit

extension ChatController {
    // MARK: Slash

    /// Loads the agent's slash commands once per appearance. The store caches them per agent.
    func loadSlashCommands() async {
        guard slashState == .idle else { return }
        slashState = .loading
        let loaded = await session.hostSettings.loadCommands(for: store.agentId)
        slashCommands = loaded
        slashError = session.hostSettings.commandError(for: store.agentId)
        slashState = .ready
        // CH29: the command list is half of the prose link context.
        syncInlineReferences()
    }

    /// The query while the draft is exactly one slash-command token, else nil.
    func slashQuery(in text: String) -> String? {
        ComposerSlash.query(in: text)
    }

    /// The menu's rows: the client commands first, then the daemon's, with a client command's
    /// claimed name or alias hiding a daemon command of the same name (upstream's built-in
    /// source wins the collision).
    func filteredSlashCommands(for query: String?) -> [AgentSlashCommand] {
        let client = ClientSlashCommand.matching(query).map(\.menuRow)
        let claimed = ClientSlashCommand.claimedNames
        let daemon = slashCommands.filter { !claimed.contains($0.name) }
        guard let query, !query.isEmpty else {
            // Upstream: with nothing but Paseo's own actions to list, an empty query lists
            // nothing and waits for a search (`filterAndRankCommandAutocompleteEntries`). The
            // empty status row then tells the reader there is nothing to show.
            return daemon.isEmpty ? [] : client + daemon
        }
        let lowered = query.lowercased()
        return client + daemon.filter { $0.name.lowercased().hasPrefix(lowered) }
    }

    /// A command typed exactly into the composer, run before a send or a queue. Returns true when
    /// the draft was a command and the caller must not send or queue it.
    /// `Upstream: client-slash-commands/index.ts:46-62` and `composer/index.tsx:1866,2137`.
    @discardableResult
    func runClientSlashCommandIfNeeded(attachments: [AgentAttachment]) -> Bool {
        guard
            let command = ClientSlashCommand.resolve(
                in: store.draft, hasAttachments: !attachments.isEmpty)
        else { return false }
        return runClientSlashCommand(command)
    }

    /// A tap on a client command in the slash menu. Upstream runs an immediate command on
    /// autocomplete selection, without the attachment check the send path makes
    /// (`use-agent-autocomplete.ts:689-717`).
    @discardableResult
    func runClientSlashCommand(named name: String) -> Bool {
        guard let command = ClientSlashCommand.all.first(where: { $0.name == name })
        else { return false }
        return runClientSlashCommand(command)
    }

    /// Runs a command: the draft and its ready attachments are spent, then the agent is
    /// archived. `/clear` retargets the shell to a fresh draft built from the agent's own setup
    /// first, so the draft is on screen when the agent leaves the list
    /// (`Upstream: agent-panel.tsx:1713-1738`). `/exit` archives without the running-turn
    /// confirmation: the command is the confirmation.
    @discardableResult
    private func runClientSlashCommand(_ command: ClientSlashCommand) -> Bool {
        if command == .replaceAgentWithDraft,
            onReplaceAgentWithDraft == nil || store.agent == nil
        {
            return false
        }
        dictation.stop(keepingDraft: true)
        store.draft = ""
        DraftStore.shared.markSent(DraftKey.agent(store.agentId))
        // A command spends the composer wholesale, pills still decoding or uploading included
        // (`Upstream: runClientSlashCommand` sets `selectedAttachments` to `[]`). Leaving them
        // would keep uploading against an agent about to be archived and bring them back on undo.
        attachmentStore.clearAll(for: store.agentId, store: store)
        Haptics.light()
        if command == .replaceAgentWithDraft, let agent = store.agent {
            onReplaceAgentWithDraft?(agent)
        }
        // The screen may already be replaced by the fresh draft: the task keeps the controller
        // alive until the archive finishes.
        Task { await archiveNow() }
        return true
    }

    /// The full token (`/code-review`) when a prose link's destination is exactly a loaded
    /// command, else nil (upstream `matchCommandLink`: root-relative, complete name).
    func slashCommandToken(for url: URL) -> String? {
        let raw = url.absoluteString
        guard raw.hasPrefix("/") else { return nil }
        return slashCommands.contains(where: { "/" + $0.name == raw }) ? raw : nil
    }

    /// Inserts a command link's token into the draft (upstream `CommandHints.insert`); the
    /// slash menu sets the same token. Whatever the user had typed is kept, and the composer
    /// takes focus so typing can continue (upstream `insertCommand`).
    func insertSlashCommand(_ token: String) {
        let command = token.hasPrefix("/") ? token : "/" + token
        let current = store.draft
        // Upstream: a separating space only when the draft has text that does not already end in
        // whitespace; a whitespace-only draft is kept rather than trimmed.
        let separator = current.isEmpty || current.last?.isWhitespace == true ? "" : " "
        store.draft = current + separator + command + " "
        focusComposer?()
    }

    /// The composer's placeholder: the generic upstream string, in both modes.
    var composerPrompt: String {
        // Upstream `composer.placeholders.mobile` (en.ts:117).
        "Message, @files, /commands"
    }

}
#endif

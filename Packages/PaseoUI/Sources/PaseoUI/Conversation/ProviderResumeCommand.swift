#if canImport(UIKit)
import Foundation
import PaseoStore

/// The CLI command that reopens an agent inside its provider's own terminal. Mirrors upstream
/// `packages/app/src/utils/provider-command-templates.ts` (`PROVIDER_COMMAND_TEMPLATES`): the
/// placeholder is the provider-native session id, never the Paseo agent id.
enum ProviderResumeCommand {
    /// Provider id → resume template. The providers upstream ships; a new one without a template
    /// has no command, which the menu reports as "Resume command not available".
    static let templates: [String: String] = [
        "codex": "codex resume {sessionId}",
        "claude": "claude --resume {sessionId}",
        "hermes": "hermes --resume {sessionId}",
        "pi": "pi --session {sessionId}",
        "omp": "omp --session {sessionId}",
        "opencode": "opencode --session {sessionId}",
    ]

    static func command(provider: String, sessionId: String) -> String? {
        guard let template = templates[provider] else { return nil }
        return template.replacingOccurrences(of: "{sessionId}", with: sessionId)
    }
}

extension AgentSnapshot {
    /// The provider-native session id: `runtimeInfo` wins over the persisted handle, matching
    /// upstream's `runtimeInfo?.sessionId ?? persistence?.sessionId`
    /// (`workspace-screen.tsx` `handleCopyResumeCommand`). An empty or whitespace-only id counts
    /// as missing, like upstream's JS truthiness guard (`if (!providerSessionId)`), so we never
    /// copy a bare `claude --resume `.
    var providerSessionId: String? {
        guard
            let id = runtimeInfo?.sessionId ?? persistence?.sessionId,
            !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return nil }
        return id
    }

    /// What `Copy resume command` writes, or nil when the provider has no template or no session
    /// id has been recorded yet.
    var resumeCommand: String? {
        guard let providerSessionId else { return nil }
        return ProviderResumeCommand.command(provider: provider, sessionId: providerSessionId)
    }

    /// `Copy resume command` shared by every surface that offers it: the chat title menu, the
    /// History row and the workspace agent row. Writes the provider CLI command and reports
    /// through the menu's toast, with upstream's distinct failure labels (no session id vs. no
    /// template for the provider). One implementation keeps the three menus from drifting.
    @MainActor
    func copyResumeCommand(in toast: ToastCenter?) {
        guard let command = resumeCommand else {
            toast?.show(
                providerSessionId == nil
                    ? "Resume ID not available"
                    : "Resume command not available")
            return
        }
        Clipboard.copy(command)
        Haptics.light()
        toast?.show("Resume command copied")
    }
}
#endif

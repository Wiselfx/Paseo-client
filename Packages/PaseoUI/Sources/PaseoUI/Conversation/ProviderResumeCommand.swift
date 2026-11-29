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
    /// (`workspace-screen.tsx` `handleCopyResumeCommand`).
    var providerSessionId: String? {
        runtimeInfo?.sessionId ?? persistence?.sessionId
    }

    /// What `Copy resume command` writes, or nil when the provider has no template or no session
    /// id has been recorded yet.
    var resumeCommand: String? {
        guard let providerSessionId else { return nil }
        return ProviderResumeCommand.command(provider: provider, sessionId: providerSessionId)
    }
}
#endif

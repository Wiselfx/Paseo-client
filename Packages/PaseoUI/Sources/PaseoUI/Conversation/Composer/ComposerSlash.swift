#if canImport(UIKit)
import PaseoProtocol

/// The slash-command half of the composer's autocomplete, pure so both the conversation's
/// controller and a draft's menus ask the same question (P3).
enum ComposerSlash {
    /// The query while the draft is exactly one slash-command token, else nil.
    ///
    /// Upstream `findActiveSlashCommand` works at the cursor (`use-agent-autocomplete.ts:132-139`);
    /// both of ours treat the whole draft as the token, which is the same thing while the caret
    /// is at the end of what was typed.
    static func query(in text: String) -> String? {
        guard text.hasPrefix("/") else { return nil }
        let body = text.dropFirst()
        if body.contains(where: { $0.isWhitespace }) { return nil }
        return String(body)
    }

    /// The commands whose name starts with the query, in the daemon's order. An empty query lists
    /// every command.
    static func filtered(_ commands: [AgentSlashCommand], query: String?) -> [AgentSlashCommand] {
        guard let query, !query.isEmpty else { return commands }
        let lowered = query.lowercased()
        return commands.filter { $0.name.lowercased().hasPrefix(lowered) }
    }
}
#endif

#if canImport(UIKit)
import Foundation
import PaseoStore

/// The slash commands the app handles itself, before anything is sent to the daemon.
/// `Upstream: packages/app/src/client-slash-commands/index.ts:17-62`.
///
/// A command is recognized only as one bare token (`/exit`): an argument, an attachment or any
/// ordinary text leaves it to the daemon. Aliases resolve to the same command, and the menu lists
/// one row per command under the canonical name (upstream `f5f1ae7fa`).
enum ClientSlashCommand: Equatable, Sendable {
    case archiveAgent
    case replaceAgentWithDraft

    /// Upstream's declarations, in its order.
    static let all: [ClientSlashCommand] = [.archiveAgent, .replaceAgentWithDraft]

    var name: String {
        switch self {
        case .archiveAgent: "exit"
        case .replaceAgentWithDraft: "clear"
        }
    }

    var aliases: [String] {
        switch self {
        case .archiveAgent: ["quit", "q"]
        case .replaceAgentWithDraft: ["new"]
        }
    }

    /// The row description, matching upstream's `composer.clientCommands` copy.
    var summary: String {
        switch self {
        case .archiveAgent: "Archive the current agent"
        case .replaceAgentWithDraft: "Archive this agent and start a fresh draft"
        }
    }

    /// The row the slash menu lists. Aliases are not rows of their own.
    var menuRow: AgentSlashCommand {
        AgentSlashCommand(name: name, description: summary)
    }

    /// Every name and alias a client command claims. A daemon command with a claimed name is not
    /// listed: upstream's built-in source wins the collision.
    static var claimedNames: Set<String> {
        Set(all.flatMap { [$0.name] + $0.aliases })
    }

    /// The commands whose canonical name or one of whose aliases contains `query`, matching
    /// upstream's substring scoring (`scoreTextFields`, so `/it` finds `/exit`). An empty query
    /// lists every command; the menu decides whether to offer them.
    static func matching(_ query: String?) -> [ClientSlashCommand] {
        guard let query, !query.isEmpty else { return all }
        // Filtering user input: `localizedStandardContains` folds case and diacritics the way
        // the system does, so `/IT` and `/éxit` match too.
        return all.filter { command in
            ([command.name] + command.aliases).contains {
                $0.localizedStandardContains(query)
            }
        }
    }

    /// The command `text` is exactly, or nil for ordinary text and for commands carrying an
    /// argument or an attachment. `Upstream: resolveClientSlashCommand` (index.ts:46-62).
    static func resolve(in text: String, hasAttachments: Bool) -> ClientSlashCommand? {
        guard !hasAttachments else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("/") else { return nil }
        let name = String(trimmed.dropFirst())
        guard !name.isEmpty, !name.contains(where: { $0.isWhitespace }) else { return nil }
        return all.first { $0.name == name || $0.aliases.contains(name) }
    }
}
#endif

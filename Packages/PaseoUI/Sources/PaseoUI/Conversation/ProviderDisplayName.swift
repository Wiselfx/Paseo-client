#if canImport(UIKit)
import Foundation

/// The fallback spelling of a provider id for surfaces that have no daemon catalogue entry
/// (timeline rows, subagent rows). Picker rows read `ProviderSnapshotEntry.label` instead, which
/// is authoritative; this only keeps known product names correctly cased and title-cases anything
/// newer rather than printing a raw id.
enum ProviderDisplayName {
    static func name(for provider: String) -> String {
        switch provider {
        case "claude": "Claude"
        case "codex": "Codex"
        case "opencode": "OpenCode"
        case "pi": "Pi"
        case "omp": "OMP"
        case "gemini": "Gemini"
        case "cursor": "Cursor"
        case "copilot": "Copilot"
        default: provider.prefix(1).uppercased() + provider.dropFirst()
        }
    }
}
#endif

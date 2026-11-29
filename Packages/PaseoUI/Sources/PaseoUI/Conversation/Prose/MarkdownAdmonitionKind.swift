import Foundation

/// The five GitHub alert kinds (CH22; upstream's md4c `admonitions` extension).
///
/// A block quote whose first line is exactly `[!TYPE]` is an admonition, not a quote: the
/// marker line is consumed and the title is the kind's default. The kinds and their order are
/// md4c's.
public enum MarkdownAdmonitionKind: String, Equatable, Sendable, CaseIterable {
    case note, tip, important, warning, caution

    /// The title the alert shows when its marker line carries none.
    var defaultTitle: String {
        switch self {
        case .note: "Note"
        case .tip: "Tip"
        case .important: "Important"
        case .warning: "Warning"
        case .caution: "Caution"
        }
    }

    var symbolName: String {
        switch self {
        case .note: "info.circle"
        case .tip: "lightbulb"
        case .important: "exclamationmark.bubble"
        case .warning: "exclamationmark.triangle"
        case .caution: "exclamationmark.octagon"
        }
    }

    /// Reads a `[!TYPE]` marker line.
    ///
    /// Mirrors md4c's whole-line match: the trimmed line must be exactly `[!`, the type and `]`
    /// (length 4...15, case-insensitive). Anything after `]` — a custom title, a URL, emphasis —
    /// leaves the quote a plain quote whose marker shows literally, as upstream does. There is
    /// no custom title in the GitHub alert syntax.
    static func marker(in line: String) -> MarkdownAdmonitionKind? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.count >= 4, trimmed.count <= 15,
            trimmed.first == "[", trimmed.dropFirst().first == "!",
            trimmed.last == "]"
        else { return nil }
        return MarkdownAdmonitionKind(rawValue: trimmed.dropFirst(2).dropLast().lowercased())
    }
}

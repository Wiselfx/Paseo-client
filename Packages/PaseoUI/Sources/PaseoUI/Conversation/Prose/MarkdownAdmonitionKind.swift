import Foundation

/// The five GitHub alert kinds (CH22; upstream's md4c `admonitions` extension).
///
/// A block quote whose first line starts with `[!TYPE]` is an admonition, not a quote: the
/// marker line is not shown, an optional custom title follows the marker, and the remaining
/// lines are the body. The kinds and their order are md4c's.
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

    /// Reads a `[!TYPE]` marker and the custom title after it from the first line.
    ///
    /// GitHub and md4c match the type case-insensitively; the `[!`, `]` and type run must be
    /// contiguous, and the rest of the line (trimmed) is the title, empty when absent.
    static func marker(in text: String) -> (kind: MarkdownAdmonitionKind, title: String)? {
        var rest = text[...]
        while let first = rest.first, first == " " || first == "\t" { rest = rest.dropFirst() }
        guard rest.first == "[", rest.dropFirst().first == "!" else { return nil }
        let name = rest.dropFirst(2)
        guard let close = name.firstIndex(of: "]") else { return nil }
        guard let kind = MarkdownAdmonitionKind(rawValue: name[..<close].lowercased()) else {
            return nil
        }
        let title = String(name[name.index(after: close)...])
            .trimmingCharacters(in: .whitespaces)
        return (kind, title)
    }
}

#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// A diff line's text, coloured by the host's syntax token runs when they cover the line
/// exactly; otherwise the plain line. Colouring a partial line would drop characters, so a
/// mismatch falls back to plain text.
enum DiffLineContent {
    @MainActor
    static func text(_ text: String, tokens: [DiffHighlightToken]?, scheme: ColorScheme) -> Text {
        guard let tokens, !tokens.isEmpty, tokens.map({ $0.text }).joined() == text else {
            return Text(text.isEmpty ? " " : text)
        }
        var out = AttributedString()
        for token in tokens {
            var part = AttributedString(token.text)
            part.foregroundColor = DiffSyntaxTint.color(for: token.style, scheme: scheme)
            out += part
        }
        return out.characters.isEmpty ? Text(" ") : Text(out)
    }
}
#endif

import Foundation

/// One resolved highlight.js theme: the CSS file name the highlighter engine loads.
///
/// A value type rather than a fixed enum: the user picks a syntax theme by brand
/// (`ClaudeSyntaxTheme`, upstream's eight) and the brand resolves to a light or dark bundled
/// theme at draw time. `light` and `dark` stay as the pre-choice defaults so the engine, its
/// caches and the existing tests keep naming the same two CSS files.
public struct ClaudeCodeSyntaxTheme: RawRepresentable, Hashable, Sendable {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    /// What this app rendered before the choice existed: upstream's default "One".
    public static let light = ClaudeCodeSyntaxTheme(rawValue: "atom-one-light")
    public static let dark = ClaudeCodeSyntaxTheme(rawValue: "atom-one-dark")
}

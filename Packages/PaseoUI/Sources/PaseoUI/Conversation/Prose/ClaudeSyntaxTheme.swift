import Foundation

/// The syntax-highlighting theme the user chooses, kept independent of the app theme.
///
/// Upstream's eight (`packages/highlight/src/themes.ts:SYNTAX_THEME_OPTIONS`). The only coupling
/// to the app theme is the light/dark axis: a brand with both variants uses its light palette on
/// a light app and its dark palette on a dark app; Dracula is dark-only upstream, so it uses its
/// single palette in both.
public enum ClaudeSyntaxTheme: String, CaseIterable, Sendable {
    case github
    case catppuccin
    case dracula
    case tokyoNight = "tokyo-night"
    case one
    case nord
    case gruvbox
    case solarized

    public static let storageKey = "paseo.syntaxTheme"
    /// Upstream's default after 9f88b4e ("One").
    public static let defaultValue = ClaudeSyntaxTheme.one

    public var label: String {
        switch self {
        case .github: "GitHub"
        case .catppuccin: "Catppuccin"
        case .dracula: "Dracula"
        case .tokyoNight: "Tokyo Night"
        case .one: "One"
        case .nord: "Nord"
        case .gruvbox: "Gruvbox"
        case .solarized: "Solarized"
        }
    }

    /// The bundled highlight.js theme for the app's active scheme.
    ///
    /// Highlights colors only; the code frame's background keeps following the app theme, as
    /// upstream's does. The engine (HighlighterSwift 3.1.0) ships highlight.js themes only, so
    /// Catppuccin and light Nord — which upstream defines with its own tables — use the nearest
    /// bundled palettes: Rose Pine for Catppuccin (pastel mauve/gold on Latte/Moon surfaces) and
    /// Atelier Savanna Light for Nord (its cool blue keywords). The other six are exact matches.
    public func resolved(dark: Bool) -> ClaudeCodeSyntaxTheme {
        let name: String
        switch (self, dark) {
        case (.github, false): name = "github"
        case (.github, true): name = "github-dark"
        case (.catppuccin, false): name = "rose-pine-dawn"
        case (.catppuccin, true): name = "rose-pine-moon"
        case (.dracula, _): name = "dracula"
        case (.tokyoNight, false): name = "tokyo-night-light"
        case (.tokyoNight, true): name = "tokyo-night-dark"
        case (.one, false): name = "atom-one-light"
        case (.one, true): name = "atom-one-dark"
        case (.nord, false): name = "atelier-savanna-light"
        case (.nord, true): name = "nord"
        case (.gruvbox, false): name = "gruvbox-light"
        case (.gruvbox, true): name = "gruvbox-dark"
        case (.solarized, false): name = "solarized-light"
        case (.solarized, true): name = "solarized-dark"
        }
        return ClaudeCodeSyntaxTheme(rawValue: name)
    }
}

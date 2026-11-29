#if canImport(UIKit)
import SwiftUI

/// Colours for the host's syntax token roles.
///
/// The host sends a semantic role per run (`keyword`, `string`, `attribute`, …); the client owns
/// the palette, exactly as upstream's `syntaxTokenStyleFor` reads the app theme. These are the One
/// theme's roles — the theme the app's code blocks use (atom-one dark/light) — so a diff and a
/// fenced block show the same colours.
/// Source: `oneLight`/`oneDark` in `packages/highlight/src/themes.ts`.
@MainActor
enum DiffSyntaxTint {
    static func color(for style: String?, scheme: ColorScheme) -> Color {
        guard let role = style?.split(separator: " ").first.map({ String($0) }) else {
            return Palette.ink
        }
        let dark = scheme == .dark
        switch role {
        case "keyword":
            return rgb(dark ? 0xC678DD : 0xA626A4)
        case "comment", "meta":
            return rgb(dark ? 0x5C6370 : 0xA0A1A7)
        case "string", "regexp", "link":
            return rgb(dark ? 0x98C379 : 0x50A14F)
        case "number", "literal", "escape", "attribute", "property":
            return rgb(dark ? 0xD19A66 : 0x986801)
        case "function", "definition", "heading":
            return rgb(dark ? 0x61AFEF : 0x4078F2)
        case "class", "type":
            return rgb(dark ? 0xE5C07B : 0xC18401)
        case "tag":
            return rgb(dark ? 0xE06C75 : 0xE45649)
        case "operator":
            return rgb(dark ? 0x56B6C2 : 0x0184BC)
        case "variable", "punctuation":
            return rgb(dark ? 0xABB2BF : 0x383A42)
        case "diffAddition":
            return rgb(dark ? 0x98C379 : 0x348233)
        case "diffDeletion":
            return rgb(dark ? 0xE06C75 : 0xD63B2F)
        default:
            return Palette.ink
        }
    }

    private static func rgb(_ hex: UInt32) -> Color {
        Color(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255)
    }
}
#endif

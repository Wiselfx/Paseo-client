#if canImport(UIKit)
import SwiftUI
import Synchronization
import UIKit

/// Prose keeps its own sizes (`Conversation/Prose/`); this is the one cached builder it uses.
/// `relativeTo: .body` keeps the shifted Dynamic Type scaling prose with the rest of the app.
enum ProseFonts {
    static let serifName = Typography.resolvedSerifName

    private struct Key: Hashable {
        let face: TextRole.Face
        let size: CGFloat
        let relativeTo: Font.TextStyle
        let weight: Font.Weight
        let italic: Bool
        /// Included so changing the Code font setting builds the new family, not the old face.
        let family: String
        /// The effective content-size category: a face scaled through `UIFontMetrics` is baked
        /// once, so a size change must be a new key.
        let contentSize: String
    }

    private static let fonts = Mutex<[Key: Font]>([:])

    /// Serif prose, from the system face (`scaledSystem`); the bundled-face path is gone.
    static func serif(
        size: CGFloat, relativeTo: Font.TextStyle = .body, weight: Font.Weight = .regular,
        italic: Bool = false
    ) -> Font {
        font(.serif, size: size, relativeTo: relativeTo, weight: weight, italic: italic)
    }

    static func sans(size: CGFloat, relativeTo: Font.TextStyle = .body, weight: Font.Weight = .regular) -> Font {
        font(.sans, size: size, relativeTo: relativeTo, weight: weight)
    }

    static func mono(size: CGFloat, relativeTo: Font.TextStyle = .body, weight: Font.Weight = .regular) -> Font {
        font(.mono, size: size, relativeTo: relativeTo, weight: weight)
    }

    /// The one place a family, size, weight and slant become a `Font`, cached by all four.
    static func font(
        _ face: TextRole.Face, size: CGFloat, relativeTo style: Font.TextStyle, weight: Font.Weight,
        italic: Bool = false, contentSize: UIContentSizeCategory? = nil
    ) -> Font {
        // A user-chosen code family replaces the system mono face everywhere code is drawn (code
        // blocks, diffs, terminal output). Read before the cache lookup so a cache hit still
        // subscribes the calling view to the setting (see `AppearanceSettingsStore`).
        let family = face == .mono ? AppearanceSettingsStore.currentCodeFontFamily() : ""
        // The category SwiftUI resolves this face against; part of the key so an OS or in-app
        // Content size change rebuilds the sizes `UIFontMetrics` bakes.
        let category = contentSize ?? Typography.effectiveContentSize()
        let key = Key(
            face: face, size: size, relativeTo: style, weight: weight, italic: italic,
            family: family, contentSize: category.rawValue)
        return fonts.withLock { cache in
            if let hit = cache[key] { return hit }
            let font: Font
            if !family.isEmpty, Self.resolves(family, size: size) {
                var built = Font.custom(family, size: size, relativeTo: style)
                if weight != .regular { built = built.weight(weight) }
                if italic { built = built.italic() }
                font = built
            } else {
                // An empty or unresolved family uses the system face. `.mono` is the system
                // monospaced face, so a typo in the Code font field still renders monospace.
                switch face {
                case .serif:
                    font = Typography.scaledSystem(
                        size: size, relativeTo: style, design: .serif, weight: weight,
                        contentSize: category, italic: italic)
                case .sans:
                    font = Typography.scaledSystem(
                        size: size, relativeTo: style, design: .default, weight: weight,
                        contentSize: category, italic: italic)
                case .mono:
                    font = Typography.scaledSystem(
                        size: size, relativeTo: style, design: .monospaced, weight: weight,
                        contentSize: category, italic: italic)
                }
            }
            cache[key] = font
            return font
        }
    }

    /// Whether the system can draw the chosen code family. `Font.custom` silently falls back to a
    /// proportional face for an unknown name (losing monospace); accept both a PostScript name and
    /// a family name the font picker offers, and otherwise use the system mono face.
    private static func resolves(_ family: String, size: CGFloat) -> Bool {
        UIFont(name: family, size: size) != nil || UIFont.familyNames.contains(family)
    }
}
#endif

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
    }

    private static let fonts = Mutex<[Key: Font]>([:])

    /// Real faces, not modifiers: each bundled family declares a named instance per weight and
    /// slant, and `.weight(_:)`/`.italic()` do not reliably select one. `ProseFaceTable` picks the
    /// face name; this builds it.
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
        italic: Bool = false
    ) -> Font {
        // A user-chosen code family replaces the system mono face everywhere code is drawn (code
        // blocks, diffs, terminal output). An unresolvable family falls back to the system face.
        // Read before the cache lookup so a cache hit still subscribes the calling view to the
        // setting (see `AppearanceSettingsStore`).
        let family = face == .mono ? AppearanceSettingsStore.currentCodeFontFamily() : ""
        let key = Key(
            face: face, size: size, relativeTo: style, weight: weight, italic: italic,
            family: family)
        return fonts.withLock { cache in
            if let hit = cache[key] { return hit }
            let font: Font
            if !family.isEmpty {
                var built = Font.custom(family, size: size, relativeTo: style)
                if weight != .regular { built = built.weight(weight) }
                if italic { built = built.italic() }
                font = built
            } else if Typography.baseName(face) != nil {
                // A real face gets no `.weight()`/`.italic()`: the file declares the instance, and
                // the modifier was the bug. A named instance CoreText does not expose falls back
                // to the family's regular roman, which keeps the modifiers it had before.
                let resolved = ProseFaceTable.face(face, weight: weight, italic: italic)
                var built = Font.custom(resolved.postScriptName, size: size, relativeTo: style)
                if let visible = ProseFaceTable.visibleWeight(resolved, requested: weight) {
                    built = built.weight(visible)
                }
                if ProseFaceTable.visibleItalic(resolved, requested: italic) {
                    built = built.italic()
                }
                font = built
            } else {
                switch face {
                case .serif:
                    font = Typography.scaledSystem(size: size, relativeTo: style, design: .serif, weight: weight, italic: italic)
                case .sans:
                    font = Typography.scaledSystem(size: size, relativeTo: style, design: .default, weight: weight, italic: italic)
                case .mono:
                    font = Typography.scaledSystem(size: size, relativeTo: style, design: .monospaced, weight: weight, italic: italic)
                }
            }
            cache[key] = font
            return font
        }
    }
}
#endif

#if canImport(UIKit)
import SwiftUI
import Synchronization
import UIKit

extension Font {
    /// The one way to get a text font.
    static func paseo(_ role: TextRole, weight: Font.Weight? = nil) -> Font {
        Typography.font(role, weight: weight ?? role.bakedWeight)
    }

    /// The one way to get an icon font.
    static func glyph(_ size: GlyphSize, weight: Font.Weight = .regular) -> Font {
        Typography.glyph(size, weight: weight)
    }

    /// An icon inside a control whose box is fixed: the size is absolute and never follows
    /// Dynamic Type, so the glyph cannot grow out of its 44 pt target. Icons only; text always
    /// uses `.paseo`.
    static func fixedGlyph(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight)
    }
}
/// Face and font resolution: the bundled faces are resolved once, fonts are cached by role,
/// and the fallback keeps the requested size (the text style's system font scaled by
/// `size / base`, so SwiftUI still resolves it against the Dynamic Type environment).
enum Typography {
    /// Claude iOS's chat body (V5): assistant prose, your bubbles and the composer all sit at
    /// 17 pt, and everything around them is measured from it. Outside prose, name this, not
    /// `ClaudeTypography`.
    static let chatBodySize: CGFloat = 17

    // The three bundled-family name statics (`serifName`/`sansName`/`monoName`) were removed with
    // the bundled face pipeline. `baseName` and `resolvedSerifName` stay only until P20 deletes
    // their last readers (`ProseFaceTable`, `ClaudeTypography`); nothing in the live path uses
    // them, because the app reads in Apple's own faces.

    /// The app reads in Apple's own faces: New York (serif), SF Pro (sans) and SF Mono (mono), through
    /// the system font API (`scaledSystem`). They are free to use on Apple platforms, need no font
    /// files or registration, size optically by themselves and follow Dynamic Type. No bundled family
    /// is chosen, so this answers nil for every family (the bundled files stay in the repo, unused).
    static func baseName(_ family: TextRole.Face) -> String? { nil }

    /// The serif face name the Markdown theme wants, resolved once.
    static let resolvedSerifName: String = ClaudeFontResources.newsreader

    private struct Key: Hashable {
        let role: TextRole
        let weight: Font.Weight?
        /// Included so changing Interface size builds a new face instead of serving the old one.
        let scale: CGFloat
        /// The effective content-size category, so an OS or in-app Content size change builds a
        /// new face instead of serving the one baked at first use.
        let contentSize: String
    }

    private static let fonts = Mutex<[Key: Font]>([:])

    static func font(_ role: TextRole, weight: Font.Weight?) -> Font {
        // Interface size scales the interface ramp only: code text stays absolute (upstream
        // `scaleFontSize` skips `code`, which Code size owns). Reading the settings here — before
        // the cache lookup, so a cache hit still subscribes — makes the calling view observe them.
        let scale = role.face == .mono ? 1 : AppearanceSettingsStore.currentInterfaceScale()
        let contentSize = effectiveContentSize()
        let key = Key(
            role: role, weight: weight, scale: scale, contentSize: contentSize.rawValue)
        return fonts.withLock { cache in
            if let hit = cache[key] { return hit }
            let font = make(
                role: role, weight: weight ?? .regular, scale: scale, contentSize: contentSize)
            cache[key] = font
            return font
        }
    }

    /// A role's font: the family's real face at the role's size scaled by Interface size, from the
    /// one builder prose uses.
    private static func make(
        role: TextRole, weight: Font.Weight, scale: CGFloat, contentSize: UIContentSizeCategory
    ) -> Font {
        ProseFonts.font(
            role.face, size: role.size * scale, relativeTo: role.relativeTo, weight: weight,
            italic: false, contentSize: contentSize)
    }

    private struct GlyphKey: Hashable {
        let size: GlyphSize
        let weight: Font.Weight
        /// The effective content-size category: glyphs scaled through `UIFontMetrics` must rebuild
        /// when the size changes.
        let contentSize: String
    }

    private static let glyphs = Mutex<[GlyphKey: Font]>([:])

    static func glyph(_ size: GlyphSize, weight: Font.Weight) -> Font {
        let contentSize = effectiveContentSize()
        let key = GlyphKey(
            size: size, weight: weight, contentSize: contentSize.rawValue)
        return glyphs.withLock { cache in
            if let hit = cache[key] { return hit }
            let font = scaledSystem(
                size: size.size, relativeTo: .body, design: .default, weight: weight,
                contentSize: contentSize)
            cache[key] = font
            return font
        }
    }

    /// The category SwiftUI resolves Dynamic Type against: the system category shifted by the
    /// in-app Content step, exactly like `RootView` shifts `\.dynamicTypeSize`. Read before a
    /// cache lookup so a size change reaches the roles whose size differs from their text style's
    /// base (callout, largeTitle, prose headings, glyphs), which cannot resolve themselves.
    static func effectiveContentSize() -> UIContentSizeCategory {
        AppearanceSettingsStore.currentSystemContentSize()
            .shifted(by: ClaudeTextScale.content().step)
    }

    /// The fallback face at the role's size, as a `Font`. A size that is its text style's own default
    /// (`.body` 17, `.footnote` 13, `.title3` 20 ...) takes that style's system `Font`, which SwiftUI
    /// resolves against the Dynamic Type environment, so the `.dynamicTypeSize` shift that code
    /// containers apply reaches it. Any other size stays a fixed face built once through
    /// `UIFontMetrics`: SwiftUI has no public way to scale a system face by a ratio.
    static func scaledSystem(
        size: CGFloat, relativeTo style: Font.TextStyle, design: UIFontDescriptor.SystemDesign,
        weight: Font.Weight, contentSize: UIContentSizeCategory, italic: Bool = false
    ) -> Font {
        let base = UIFont.preferredFont(
            forTextStyle: style.uiTextStyle,
            compatibleWith: UITraitCollection(preferredContentSizeCategory: .large)
        ).pointSize
        if abs(size - base) < 0.01 {
            let swiftDesign: Font.Design =
                switch design {
                case .serif: .serif
                case .monospaced: .monospaced
                case .rounded: .rounded
                default: .default
                }
            let font = Font.system(style, design: swiftDesign, weight: weight)
            return italic ? font.italic() : font
        }
        let system = UIFont.systemFont(ofSize: size, weight: weight.uiWeight)
        var descriptor = system.fontDescriptor.withDesign(design) ?? system.fontDescriptor
        if italic { descriptor = descriptor.withSymbolicTraits(.traitItalic) ?? descriptor }
        let face = UIFont(descriptor: descriptor, size: size)
        // Scale against the observed category explicitly: ambient traits would bake the size the
        // first caller happened to see, which is the freeze this fixes.
        return Font(
            UIFontMetrics(forTextStyle: style.uiTextStyle).scaledFont(
                for: face, compatibleWith: UITraitCollection(preferredContentSizeCategory: contentSize)))
    }

    /// The same face and size a role's `Font` draws with, as a `UIFont`, for the UIKit views that
    /// have to set a font themselves (the composer's text view). Scaled through `UIFontMetrics`
    /// for the role's text style, so `adjustsFontForContentSizeCategory` keeps working.
    static func uiFont(_ role: TextRole, weight: Font.Weight = .regular) -> UIFont {
        let resolvedWeight = role.bakedWeight ?? weight
        // Code roles stay absolute, like `font(_:weight:)`.
        let scale = role.face == .mono ? 1 : AppearanceSettingsStore.currentInterfaceScale()
        let size = role.size * scale
        let system = UIFont.systemFont(ofSize: size, weight: resolvedWeight.uiWeight)
        let base: UIFont
        switch role.face {
        case .sans:
            base = system
        case .serif:
            base = system.fontDescriptor.withDesign(.serif).map { UIFont(descriptor: $0, size: size) } ?? system
        case .mono:
            base = UIFont.monospacedSystemFont(ofSize: size, weight: resolvedWeight.uiWeight)
        }
        return UIFontMetrics(forTextStyle: role.relativeTo.uiTextStyle).scaledFont(for: base)
    }
}
extension Font.Weight {
    var uiWeight: UIFont.Weight {
        switch self {
        case .ultraLight: .ultraLight
        case .thin: .thin
        case .light: .light
        case .medium: .medium
        case .semibold: .semibold
        case .bold: .bold
        case .heavy: .heavy
        case .black: .black
        default: .regular
        }
    }
}
extension Font.TextStyle {
    var uiTextStyle: UIFont.TextStyle {
        switch self {
        case .largeTitle: .largeTitle
        case .title: .title1
        case .title2: .title2
        case .title3: .title3
        case .headline: .headline
        case .subheadline: .subheadline
        case .body: .body
        case .callout: .callout
        case .footnote: .footnote
        case .caption: .caption1
        case .caption2: .caption2
        default: .body
        }
    }
}
extension DynamicTypeSize {
    /// `self` moved along the size ladder by `steps`, clamped to the ends.
    public func shifted(by steps: Int) -> DynamicTypeSize {
        guard steps != 0 else { return self }
        let ladder = DynamicTypeSize.allCases
        guard let index = ladder.firstIndex(of: self) else { return self }
        let target = min(max(index + steps, 0), ladder.count - 1)
        return ladder[target]
    }
}
extension UIContentSizeCategory {
    /// The categories in the same ladder order as `DynamicTypeSize.allCases`.
    private static let ladder: [UIContentSizeCategory] = [
        .extraSmall, .small, .medium, .large, .extraLarge, .extraExtraLarge,
        .extraExtraExtraLarge, .accessibilityMedium, .accessibilityLarge,
        .accessibilityExtraLarge, .accessibilityExtraExtraLarge,
        .accessibilityExtraExtraExtraLarge,
    ]

    /// The Dynamic Type size this category names. `.unspecified` and anything unknown read as
    /// `.large`, the reference size `UIFontMetrics` scales relative to.
    var dynamicTypeSize: DynamicTypeSize {
        let sizes = DynamicTypeSize.allCases
        if let index = Self.ladder.firstIndex(of: self), sizes.indices.contains(index) {
            return sizes[index]
        }
        return .large
    }

    init(dynamicTypeSize: DynamicTypeSize) {
        if let index = DynamicTypeSize.allCases.firstIndex(of: dynamicTypeSize),
            Self.ladder.indices.contains(index)
        {
            self = Self.ladder[index]
        } else {
            self = .large
        }
    }

    /// `self` moved along the same ladder as `DynamicTypeSize.shifted(by:)`, clamped to the ends.
    func shifted(by steps: Int) -> UIContentSizeCategory {
        UIContentSizeCategory(dynamicTypeSize: dynamicTypeSize.shifted(by: steps))
    }
}
/// The code text size step (S = −1, M = 0, L = +1, XL = +2), set by `RootView`. Code containers
/// apply it with `.dynamicTypeSize(current shifted by codeSizeStep)`.
extension EnvironmentValues {
    @Entry public var codeSizeStep = 0
}
extension View {
    /// Scale a code container by the Code size setting on top of the content Dynamic Type size.
    func codeTypeScale() -> some View {
        modifier(CodeTypeScale())
    }
}
#endif

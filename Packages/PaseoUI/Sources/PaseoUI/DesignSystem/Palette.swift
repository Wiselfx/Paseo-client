#if canImport(UIKit)
import PaseoStore
import SwiftUI
import UIKit

extension UITraitCollection {
    var pureBlack: Bool { self[PureBlackTrait.self] }
    var themeChoice: ClaudeAppearance { self[ThemeChoiceTrait.self] }
}
extension EnvironmentValues {
    public var pureBlack: Bool {
        get { self[PureBlackKey.self] }
        set { self[PureBlackKey.self] = newValue }
    }
    /// The selected theme variant. Read by the palette through the bridged UIKit trait, so a
    /// switch redraws live (`ClaudeAppearance`, `ThemeChoiceTrait`).
    public var themeChoice: ClaudeAppearance {
        get { self[ThemeChoiceKey.self] }
        set { self[ThemeChoiceKey.self] = newValue }
    }
}
extension UITraitCollection {
    var accent: ClaudeAccent { self[AccentTrait.self] }
}
extension EnvironmentValues {
    public var accent: ClaudeAccent {
        get { self[AccentKey.self] }
        set { self[AccentKey.self] = newValue }
    }
}
/// The app's palette (ClaudeUI's tokens extended with the DSH turn tokens; see
/// `docs/research/08-dsh-live-observation.md` §5, which overrides doc 06).
enum Palette {
    /// The dark-surface variants the appearance picker offers, plus Light and Pure black.
    /// Values follow `packages/app/src/styles/theme.ts` so picking Zinc, Midnight, Claude or
    /// Ghostty repaints the surfaces, ink and code canvas — not only the picker's ring.
    private struct ThemeTint: @unchecked Sendable {
        let background: UIColor
        let sidebar: UIColor
        let panel: UIColor
        let composer: UIColor
        let codeSurface: UIColor
        let ink: UIColor
        let secondaryInk: UIColor
        let tertiaryInk: UIColor
        let captionInk: UIColor

        static func colour(_ red: UInt8, _ green: UInt8, _ blue: UInt8) -> UIColor {
            UIColor(
                red: CGFloat(red) / 255, green: CGFloat(green) / 255, blue: CGFloat(blue) / 255,
                alpha: 1)
        }

        static let light = ThemeTint(
            background: colour(252, 252, 251), sidebar: colour(244, 243, 239), panel: .white,
            composer: UIColor(white: 0.99, alpha: 1), codeSurface: .white,
            ink: colour(11, 11, 11), secondaryInk: colour(82, 81, 78),
            tertiaryInk: colour(137, 135, 129), captionInk: colour(111, 111, 111))
        static let dark = ThemeTint(
            background: colour(21, 21, 21), sidebar: colour(11, 11, 11),
            panel: colour(26, 26, 25), composer: colour(32, 32, 31),
            codeSurface: colour(33, 33, 33), ink: colour(240, 239, 236),
            secondaryInk: colour(195, 194, 183), tertiaryInk: colour(137, 135, 129),
            captionInk: colour(127, 127, 127))
        static let pureBlack = ThemeTint(
            background: .black, sidebar: colour(7, 7, 7), panel: colour(15, 15, 15),
            composer: colour(18, 18, 18), codeSurface: colour(17, 17, 17),
            ink: colour(240, 239, 236), secondaryInk: colour(195, 194, 183),
            tertiaryInk: colour(137, 135, 129), captionInk: colour(127, 127, 127))
        static let zinc = ThemeTint(
            background: colour(24, 24, 27), sidebar: colour(19, 19, 22),
            panel: colour(31, 31, 34), composer: colour(39, 39, 42),
            codeSurface: colour(31, 31, 34), ink: colour(250, 250, 250),
            secondaryInk: colour(161, 161, 170), tertiaryInk: colour(113, 113, 122),
            captionInk: colour(133, 133, 140))
        static let midnight = ThemeTint(
            background: colour(22, 24, 32), sidebar: colour(18, 20, 32),
            panel: colour(28, 30, 39), composer: colour(37, 39, 49),
            codeSurface: colour(28, 30, 39), ink: colour(250, 250, 250),
            secondaryInk: colour(154, 157, 176), tertiaryInk: colour(107, 110, 130),
            captionInk: colour(132, 134, 150))
        static let claude = ThemeTint(
            background: colour(31, 31, 30), sidebar: colour(26, 25, 24),
            panel: colour(38, 37, 35), composer: colour(47, 45, 43),
            codeSurface: colour(38, 37, 35), ink: colour(250, 250, 250),
            secondaryInk: colour(173, 169, 165), tertiaryInk: colour(120, 116, 111),
            captionInk: colour(140, 136, 131))
        static let ghostty = ThemeTint(
            background: colour(40, 44, 52), sidebar: colour(33, 37, 45),
            panel: colour(47, 51, 61), composer: colour(56, 60, 72),
            codeSurface: colour(47, 51, 61), ink: colour(250, 250, 250),
            secondaryInk: colour(200, 204, 216), tertiaryInk: colour(160, 164, 178),
            captionInk: colour(155, 159, 172))
    }

    /// Resolves the tint for the traits a dynamic colour is drawn with. Light follows the light
    /// palette whatever the variant says; a dark scheme picks the selected variant.
    private static func tint(_ traits: UITraitCollection) -> ThemeTint {
        if traits.pureBlack || traits.themeChoice == .pureBlack { return .pureBlack }
        guard traits.userInterfaceStyle == .dark else { return .light }
        switch traits.themeChoice {
        case .zinc: return .zinc
        case .midnight: return .midnight
        case .claude: return .claude
        case .ghostty: return .ghostty
        case .system, .light, .dark, .pureBlack: return .dark
        }
    }

    /// The chat canvas: #151515 in dark, #FCFCFB in light (OCU §12.4, §12.5).
    static let backgroundUIColor = UIColor { tint($0).background }
    static let background = Color(uiColor: backgroundUIColor)
    /// The sidebar's canvas, one step below the chat: #0B0B0B in dark, #F4F3EF in light
    /// (Claude's sidebar; OCU §12.4, §12.5).
    static let sidebarUIColor = UIColor { tint($0).sidebar }
    static let sidebar = Color(uiColor: sidebarUIColor)
    /// Cards: #FFFFFF in light, #1A1A19 in dark (OCU §12.4).
    static let panel = Color(uiColor: UIColor { tint($0).panel })
    /// A lifted gray composer card, #20201F in dark (OCU §12.4).
    static let composerColor = UIColor { tint($0).composer }
    static let composer = Color(uiColor: composerColor)
    /// The card's resting hairline: 10 % white in dark, a light gray in light.
    static let composerBorderColor = UIColor {
        $0.userInterfaceStyle == .dark
            ? UIColor(white: 1, alpha: 0.10) : UIColor(white: 0.79, alpha: 1)
    }
    static let composerBorder = Color(uiColor: composerBorderColor)
    /// The focused card's hairline: a neutral step up from `composerBorder`, never the accent
    /// (upstream 0d215ecf29's `surface4`). Opaque so it reads the same over every card fill.
    static let composerBorderFocusedColor = UIColor { traits in
        if traits[PureBlackTrait.self] { return UIColor(white: 0.40, alpha: 1) }
        return traits.userInterfaceStyle == .dark
            ? UIColor(white: 0.42, alpha: 1) : UIColor(white: 0.58, alpha: 1)
    }
    static let composerBorderFocused = Color(uiColor: composerBorderFocusedColor)
    /// The composer's lift in light: black at 6 % (E1 §4). In dark the card is lighter than the
    /// canvas already, and a black shadow under it would just muddy the edge.
    static let composerShadow = Color(
        uiColor: UIColor {
            $0.userInterfaceStyle == .dark
                ? UIColor(white: 0, alpha: 0) : UIColor(white: 0, alpha: 0.06)
        })
    static func adaptive(light: Double, dark: Double, pureBlack: Double? = nil) -> Color {
        Color(
            uiColor: UIColor { traits in
                if traits[PureBlackTrait.self] {
                    return UIColor(white: pureBlack ?? dark, alpha: 1)
                }
                return traits.userInterfaceStyle == .dark
                    ? UIColor(white: dark, alpha: 1) : UIColor(white: light, alpha: 1)
            })
    }
    static let orange = Color(red: 217 / 255, green: 119 / 255, blue: 87 / 255)

    // MARK: Accent

    /// The accent fill: the send button and live voice. Claude is the clay in both themes;
    /// Paseo is upstream's `#20744A`, one step lighter in dark so it keeps contrast on #151515.
    /// Brand marks keep `orange`.
    static let accentColor = UIColor { traits in
        switch traits[AccentTrait.self] {
        case .claude:
            return UIColor(red: 217 / 255, green: 119 / 255, blue: 87 / 255, alpha: 1)
        case .paseo:
            return traits.userInterfaceStyle == .dark
                ? UIColor(red: 46 / 255, green: 138 / 255, blue: 92 / 255, alpha: 1)
                : UIColor(red: 32 / 255, green: 116 / 255, blue: 74 / 255, alpha: 1)
        }
    }
    static let accent = Color(uiColor: accentColor)

    /// Accent-coloured glyphs and text. Paseo's dark value is upstream's `accentBright`.
    static let accentInk = Color(uiColor: UIColor { traits in
        switch traits[AccentTrait.self] {
        case .claude:
            return UIColor(red: 217 / 255, green: 119 / 255, blue: 87 / 255, alpha: 1)
        case .paseo:
            return traits.userInterfaceStyle == .dark
                ? UIColor(red: 124 / 255, green: 203 / 255, blue: 160 / 255, alpha: 1)
                : UIColor(red: 32 / 255, green: 116 / 255, blue: 74 / 255, alpha: 1)
        }
    })

    /// The glyph on an accent fill: white in both themes, for both accents.
    static let onAccent = Color(uiColor: UIColor { _ in .white })
    /// The animated-badge wash (G3 §4.6): black at 60 % in both themes, so the GIF bugle
    /// reads on light and dark photos alike; the text is always white.
    static let mediaBadge = Color.black.opacity(0.6)
    static let onMediaBadge = Color.white
    /// A thumbnail's wash while its bytes go up (J3 §1): black at 35 % in both themes, so the
    /// composer's progress ring reads on any image, exactly as the composer has always drawn it.
    static let mediaDim = Color.black.opacity(0.35)
    /// The stronger wash over a tile whose action failed (J3 §1): black at 45 %.
    static let mediaScrim = Color.black.opacity(0.45)
    /// The wash under a white glyph on a tile's corner (J3 §1): the attachment pill's remove "x".
    static let mediaControl = Color.black.opacity(0.6)

    // MARK: DSH tokens

    /// The ink the whole app paints text with: #0B0B0B light / #F0EFEC dark (OCU §12.1).
    static let inkColor = UIColor { tint($0).ink }
    static let ink = Color(uiColor: inkColor)
    /// The prose link colour, the accent blue: #184F95 light / #6DA7EC dark (OCU §12.2).
    static let proseLink = Color(
        uiColor: UIColor {
            $0.userInterfaceStyle == .dark
                ? UIColor(red: 109 / 255, green: 167 / 255, blue: 236 / 255, alpha: 1)
                : UIColor(red: 24 / 255, green: 79 / 255, blue: 149 / 255, alpha: 1)
        })
    /// The code-block surface: #FFFFFF light / #212121 dark (`--dsw-alias-markdown-code-block`).
    static let codeSurface = Color(uiColor: UIColor { tint($0).codeSurface })
    /// `--dsh-claude-inline-code-bg`: rgba(6,6,6,0.05) light / rgba(255,255,255,0.05) dark.
    static let inlineCodeFill = Color(
        uiColor: UIColor {
            $0.userInterfaceStyle == .dark
                ? UIColor(white: 1, alpha: 0.05)
                : UIColor(red: 6 / 255, green: 6 / 255, blue: 6 / 255, alpha: 0.05)
        })
    /// The blockquote's wash: rgba(20,20,19,0.04) light / rgba(250,249,245,0.06) dark.
    static let quoteWash = Color(
        uiColor: UIColor {
            $0.userInterfaceStyle == .dark
                ? UIColor(red: 250 / 255, green: 249 / 255, blue: 245 / 255, alpha: 0.06)
                : UIColor(red: 20 / 255, green: 20 / 255, blue: 19 / 255, alpha: 0.04)
        })
    /// Secondary label: #52514E light / #C3C2B7 dark (OCU §12.1).
    static let secondaryInk = Color(uiColor: UIColor { tint($0).secondaryInk })
    /// Tertiary label: #898781 in both modes (OCU §12.1); variants use their muted ink.
    static let tertiaryInk = Color(uiColor: UIColor { tint($0).tertiaryInk })
    /// Compact metadata ink, raised to the WCAG AA 4.5:1 floor against every tint's canvas
    /// (chat and sidebar). It is text, not decoration, so it replaces upstream's lighter
    /// #B2ACAD / #776F71 caption alias.
    static let captionInkColor = UIColor { tint($0).captionInk }
    static let captionInk = Color(uiColor: captionInkColor)
    /// 10 % black in light / 10 % white in dark, drawn at 0.5 pt (OCU §12.6).
    static let divider = Color(
        uiColor: UIColor {
            $0.userInterfaceStyle == .dark
                ? UIColor(white: 1, alpha: 0.10) : UIColor(white: 0, alpha: 0.10)
        })
    /// Card edge: 10 % black in light / 10 % white in dark (OCU §12.6).
    static let cardBorder = Color(
        uiColor: UIColor {
            $0.userInterfaceStyle == .dark
                ? UIColor(white: 1, alpha: 0.10) : UIColor(white: 0, alpha: 0.10)
        })
    /// Your bubble. Paseo: iMessage blue (#007AFF light / #0A84FF dark, Apple's system blue), the same
    /// blue as the send button. Claude: #F0EFEC light / translucent white 6 % dark (OCU §12.7).
    static let userBubble = Color(
        uiColor: UIColor { traits in
            let dark = traits.userInterfaceStyle == .dark
            switch traits[AccentTrait.self] {
            case .paseo:
                return dark
                    ? UIColor(red: 10 / 255, green: 132 / 255, blue: 255 / 255, alpha: 1)
                    : UIColor(red: 0, green: 122 / 255, blue: 255 / 255, alpha: 1)
            case .claude:
                return dark
                    ? UIColor(white: 1, alpha: 0.06)
                    : UIColor(red: 240 / 255, green: 239 / 255, blue: 236 / 255, alpha: 1)
            }
        })
    /// Text on your bubble: white on Paseo's blue, the ink on Claude's plate.
    static let onUserBubble = Color(
        uiColor: UIColor { traits in
            if traits[AccentTrait.self] == .paseo { return .white }
            return traits.userInterfaceStyle == .dark
                ? UIColor(red: 240 / 255, green: 239 / 255, blue: 236 / 255, alpha: 1)
                : UIColor(red: 11 / 255, green: 11 / 255, blue: 11 / 255, alpha: 1)
        })
    /// The send button (and live voice, the same morphing button): iMessage blue in Paseo, the clay in
    /// Claude.
    static let sendFill = Color(uiColor: UIColor { traits in
        switch traits[AccentTrait.self] {
        case .claude:
            return UIColor(red: 217 / 255, green: 119 / 255, blue: 87 / 255, alpha: 1)
        case .paseo:
            return traits.userInterfaceStyle == .dark
                ? UIColor(red: 10 / 255, green: 132 / 255, blue: 255 / 255, alpha: 1)
                : UIColor(red: 0, green: 122 / 255, blue: 255 / 255, alpha: 1)
        }
    })
    /// `--dsh-claude-chip`, the hover/pressed plate. The selected sidebar row reads through this
    /// token; on the darker #F4F3EF canvas the plate steps down to 0.93 so the pill stays visible
    /// (was 0.965 on #F9F9F7).
    static let chip = adaptive(light: 0.93, dark: 0.14)
    /// `--dsw-alias-state-warn-label`: #DD8629 both themes.
    static let warning = Color(red: 221 / 255, green: 134 / 255, blue: 41 / 255)
    /// The unread / finished-in-background dot.
    static let unread = Color(red: 0.165, green: 0.471, blue: 0.839)
    static let failureInk = Color(
        uiColor: UIColor {
            $0.userInterfaceStyle == .dark
                ? UIColor(red: 0.898, green: 0.404, blue: 0.357, alpha: 1)
                : UIColor(red: 0.753, green: 0.271, blue: 0.227, alpha: 1)
        })
    static let successInk = Color(
        uiColor: UIColor {
            $0.userInterfaceStyle == .dark
                ? UIColor(red: 0.435, green: 0.749, blue: 0.494, alpha: 1)
                : UIColor(red: 0.231, green: 0.545, blue: 0.310, alpha: 1)
        })
    /// The merged / "important" status ink (CH22 admonitions): upstream's `statusMerged`,
    /// #7347AF light / #A890D5 dark.
    static let importantInk = Color(
        uiColor: UIColor {
            $0.userInterfaceStyle == .dark
                ? UIColor(red: 168 / 255, green: 144 / 255, blue: 213 / 255, alpha: 1)
                : UIColor(red: 115 / 255, green: 71 / 255, blue: 175 / 255, alpha: 1)
        })
    /// The "tip" admonition ink: upstream's `statusSuccess` (#3E704A light / #6CB17B dark). The
    /// regular `successInk` is the app's own sat-green, a different token.
    static let admonitionTipInk = Color(
        uiColor: UIColor {
            $0.userInterfaceStyle == .dark
                ? UIColor(red: 108 / 255, green: 177 / 255, blue: 123 / 255, alpha: 1)
                : UIColor(red: 62 / 255, green: 112 / 255, blue: 74 / 255, alpha: 1)
        })
    /// The "warning" admonition ink: upstream's `statusWarning` (#7B5D39 light / #C09664 dark).
    /// The regular `warning` is the amber warn label (#DD8629), which is too light for text on
    /// the quote wash.
    static let admonitionWarningInk = Color(
        uiColor: UIColor {
            $0.userInterfaceStyle == .dark
                ? UIColor(red: 192 / 255, green: 150 / 255, blue: 100 / 255, alpha: 1)
                : UIColor(red: 123 / 255, green: 93 / 255, blue: 57 / 255, alpha: 1)
        })
    /// The "caution" admonition ink: upstream's `statusDanger` (#9D433B light / #D8847B dark).
    static let admonitionCautionInk = Color(
        uiColor: UIColor {
            $0.userInterfaceStyle == .dark
                ? UIColor(red: 216 / 255, green: 132 / 255, blue: 123 / 255, alpha: 1)
                : UIColor(red: 157 / 255, green: 67 / 255, blue: 59 / 255, alpha: 1)
        })

    // MARK: ANSI terminal colors (G8 C12)

    /// The 16 terminal slots, tuned to read on `codeSurface` in light, dark and pure
    /// black (pure black follows dark: the slots are hue-anchored, not canvas-matched).
    /// `ansiWhite` tracks secondary ink and `ansiBrightWhite` ink: a light slot must
    /// stay legible on a light surface, which real terminals never promise.
    private static func ansi(light: (Double, Double, Double), dark: (Double, Double, Double)) -> Color {
        Color(uiColor: UIColor {
            $0.userInterfaceStyle == .dark
                ? UIColor(red: dark.0 / 255, green: dark.1 / 255, blue: dark.2 / 255, alpha: 1)
                : UIColor(red: light.0 / 255, green: light.1 / 255, blue: light.2 / 255, alpha: 1)
        })
    }

    static let ansiBlack = ansi(light: (26, 26, 26), dark: (232, 232, 232))
    static let ansiRed = ansi(light: (176, 0, 0), dark: (255, 123, 123))
    static let ansiGreen = ansi(light: (0, 122, 0), dark: (125, 255, 138))
    static let ansiYellow = ansi(light: (138, 109, 0), dark: (255, 226, 122))
    static let ansiBlue = ansi(light: (11, 70, 218), dark: (138, 180, 255))
    static let ansiMagenta = ansi(light: (160, 0, 160), dark: (255, 123, 255))
    static let ansiCyan = ansi(light: (0, 112, 112), dark: (111, 242, 234))
    static let ansiWhite = ansi(light: (118, 118, 118), dark: (207, 207, 207))
    static let ansiBrightBlack = ansi(light: (118, 118, 118), dark: (154, 154, 154))
    static let ansiBrightRed = ansi(light: (229, 72, 77), dark: (255, 155, 155))
    static let ansiBrightGreen = ansi(light: (48, 164, 108), dark: (143, 245, 176))
    static let ansiBrightYellow = ansi(light: (138, 109, 0), dark: (255, 232, 154))
    static let ansiBrightBlue = ansi(light: (62, 99, 221), dark: (157, 185, 255))
    static let ansiBrightMagenta = ansi(light: (201, 89, 201), dark: (255, 168, 255))
    static let ansiBrightCyan = ansi(light: (18, 165, 148), dark: (127, 243, 236))
    static let ansiBrightWhite = ansi(light: (17, 17, 17), dark: (255, 255, 255))

    /// `AnsiColor` to its token.
    static func ansi(_ color: AnsiColor) -> Color {
        switch color {
        case .black: ansiBlack
        case .red: ansiRed
        case .green: ansiGreen
        case .yellow: ansiYellow
        case .blue: ansiBlue
        case .magenta: ansiMagenta
        case .cyan: ansiCyan
        case .white: ansiWhite
        case .brightBlack: ansiBrightBlack
        case .brightRed: ansiBrightRed
        case .brightGreen: ansiBrightGreen
        case .brightYellow: ansiBrightYellow
        case .brightBlue: ansiBrightBlue
        case .brightMagenta: ansiBrightMagenta
        case .brightCyan: ansiBrightCyan
        case .brightWhite: ansiBrightWhite
        }
    }

    // MARK: Diff and selection

    /// A diff line's tint and its sign ink, shared by every diff view and `+N/−N` renderer.
    static let diffAdded = successInk.opacity(0.14)
    static let diffRemoved = failureInk.opacity(0.14)
    static let diffAddedInk = successInk
    static let diffRemovedInk = failureInk
    /// Checkmarks, selected tiles and other "chosen" marks (UX-SPEC §0.1).
    static let selection = Color.blue
    /// Switch and toggle tint.
    static let toggleTint = Color.blue
}
#endif

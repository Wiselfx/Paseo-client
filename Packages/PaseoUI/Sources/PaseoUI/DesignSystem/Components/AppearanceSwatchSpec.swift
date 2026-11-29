#if canImport(UIKit)
import SwiftUI

/// The five colours one appearance tile's miniature is drawn with. Concrete values, not
/// `Palette` tokens: a tile previews a theme other than the one the app is currently in.
struct AppearanceSwatchSpec {
    let background: Color
    let sidebar: Color
    let ink: Color
    let muted: Color
    let accent: Color

    private static func colour(_ red: UInt8, _ green: UInt8, _ blue: UInt8) -> Color {
        Color(
            red: Double(red) / 255, green: Double(green) / 255, blue: Double(blue) / 255)
    }

    static let light = AppearanceSwatchSpec(
        background: colour(252, 252, 251), sidebar: colour(244, 243, 239),
        ink: colour(11, 11, 11), muted: colour(137, 135, 129), accent: colour(32, 116, 74))
    static let dark = AppearanceSwatchSpec(
        background: colour(21, 21, 21), sidebar: colour(11, 11, 11),
        ink: colour(240, 239, 236), muted: colour(195, 194, 183), accent: colour(46, 138, 92))
    static let pureBlack = AppearanceSwatchSpec(
        background: .black, sidebar: colour(7, 7, 7), ink: colour(240, 239, 236),
        muted: colour(195, 194, 183), accent: colour(46, 138, 92))
    static let zinc = AppearanceSwatchSpec(
        background: colour(24, 24, 27), sidebar: colour(19, 19, 22), ink: colour(250, 250, 250),
        muted: colour(161, 161, 170), accent: colour(228, 228, 231))
    static let midnight = AppearanceSwatchSpec(
        background: colour(22, 24, 32), sidebar: colour(18, 20, 32), ink: colour(250, 250, 250),
        muted: colour(154, 157, 176), accent: colour(59, 111, 207))
    static let claude = AppearanceSwatchSpec(
        background: colour(31, 31, 30), sidebar: colour(26, 25, 24), ink: colour(250, 250, 250),
        muted: colour(173, 169, 165), accent: colour(217, 119, 87))
    static let ghostty = AppearanceSwatchSpec(
        background: colour(40, 44, 52), sidebar: colour(33, 37, 45), ink: colour(250, 250, 250),
        muted: colour(200, 204, 216), accent: colour(53, 112, 224))

    static func spec(for choice: ClaudeAppearance) -> AppearanceSwatchSpec {
        switch choice {
        case .system, .light: .light
        case .dark: .dark
        case .zinc: .zinc
        case .midnight: .midnight
        case .claude: .claude
        case .ghostty: .ghostty
        case .pureBlack: .pureBlack
        }
    }
}
#endif

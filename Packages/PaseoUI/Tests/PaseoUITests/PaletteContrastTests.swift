import CoreGraphics
import Foundation
import Testing
import UIKit

@testable import PaseoUI

#if canImport(UIKit)
/// `captionInk` is text, not decoration: it must clear WCAG AA 4.5:1 on the chat and sidebar
/// canvases in every appearance variant. This is the one-place token fix, so the test resolves the
/// token per tint instead of trusting the literal.
@Suite struct PaletteContrastTests {
    @Test func captionInkMeetsAAOnEveryCanvas() {
        let variants: [ClaudeAppearance] = [
            .system, .light, .dark, .zinc, .midnight, .claude, .ghostty, .pureBlack,
        ]
        for variant in variants {
            for style in [UIUserInterfaceStyle.light, .dark] {
                let traits = Self.traits(style: style, theme: variant)
                let ink = Self.relativeLuminance(Palette.captionInkColor.resolvedColor(with: traits))
                let surfaces: [(String, UIColor)] = [
                    ("background", Palette.backgroundUIColor),
                    ("sidebar", Palette.sidebarUIColor),
                ]
                for (name, surface) in surfaces {
                    let canvas = Self.relativeLuminance(surface.resolvedColor(with: traits))
                    let ratio = Self.contrast(ink, canvas)
                    #expect(
                        ratio >= 4.5,
                        "captionInk on \(name) in \(variant.rawValue) (\(style == .dark ? "dark" : "light")) is \(ratio):1"
                    )
                }
            }
        }
    }

    static func traits(style: UIUserInterfaceStyle, theme: ClaudeAppearance) -> UITraitCollection {
        UITraitCollection { mutable in
            mutable.userInterfaceStyle = style
            mutable[PureBlackTrait.self] = theme == .pureBlack
            mutable[ThemeChoiceTrait.self] = theme
        }
    }

    static func relativeLuminance(_ color: UIColor) -> Double {
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0
        color.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        func linear(_ component: CGFloat) -> Double {
            let value = Double(component)
            return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    static func contrast(_ a: Double, _ b: Double) -> Double {
        (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }
}
#endif

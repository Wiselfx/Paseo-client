#if canImport(UIKit)
import SwiftTerm
import Testing
import UIKit
@testable import PaseoUI

/// The terminal's default text must follow the scheme: SwiftTerm stores the foreground as fixed
/// RGB, so a colour resolved once for the dark scheme stayed near white on the light panel.
@MainActor
struct TerminalColorsTests {
    private func luminance(_ color: UIColor) -> CGFloat {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        return 0.2126 * r + 0.7152 * g + 0.0722 * b
    }

    private func makeView(style: UIUserInterfaceStyle) -> (TerminalView, PaseoTerminalCoordinator) {
        let view = PaseoTerminalSurface(
            frame: CGRect(x: 0, y: 0, width: 320, height: 240), font: PaseoTerminalFont.current())
        setStyle(style, on: view)
        return (view, PaseoTerminalCoordinator())
    }

    /// A view outside a window only picks up a trait override once its traits are refreshed.
    private func setStyle(_ style: UIUserInterfaceStyle, on view: UIView) {
        view.traitOverrides.userInterfaceStyle = style
        view.updateTraitsIfNeeded()
    }

    @Test func lightSchemeUsesDarkInkOnTheLightPanel() {
        let (view, coordinator) = makeView(style: .light)
        #expect(view.traitCollection.userInterfaceStyle == .light)
        PaseoTerminalBackground.apply(to: view, coordinator: coordinator)
        #expect(luminance(view.nativeForegroundColor) < 0.2)
        #expect(luminance(view.nativeBackgroundColor) > 0.9)
    }

    @Test func schemeChangeReResolvesTheInk() {
        let (view, coordinator) = makeView(style: .dark)
        #expect(view.traitCollection.userInterfaceStyle == .dark)
        PaseoTerminalBackground.apply(to: view, coordinator: coordinator)
        #expect(luminance(view.nativeForegroundColor) > 0.8)

        setStyle(.light, on: view)
        PaseoTerminalBackground.apply(to: view, coordinator: coordinator)
        #expect(luminance(view.nativeForegroundColor) < 0.2)
        #expect(luminance(view.nativeBackgroundColor) > 0.9)
    }

    @Test func palettesHaveSixteenColours() {
        #expect(PaseoTerminalPalette.light.count == 16)
        #expect(PaseoTerminalPalette.dark.count == 16)
        #expect(PaseoTerminalPalette.light[3] != PaseoTerminalPalette.dark[3])
    }

    /// The palette reported to the host (OSC 10/11/12, COLORFGBG) is exactly the one the pane
    /// paints, for light, dark and pure black: one source of truth (d9497fb1e4).
    @Test func reportedPaletteMatchesThePaintedColours() {
        for (style, pureBlack) in [
            (UIUserInterfaceStyle.light, false), (.dark, false), (.dark, true),
        ] {
            let view = PaseoTerminalSurface(
                frame: CGRect(x: 0, y: 0, width: 320, height: 240),
                font: PaseoTerminalFont.current())
            view.traitOverrides.userInterfaceStyle = style
            view.traitOverrides[PureBlackTrait.self] = pureBlack
            view.updateTraitsIfNeeded()
            let coordinator = PaseoTerminalCoordinator()

            PaseoTerminalBackground.apply(to: view, coordinator: coordinator)
            let reported = PaseoTerminalBackground.defaultColors(for: view.traitCollection)

            #expect(hex(view.nativeForegroundColor) == reported.foreground)
            #expect(hex(view.nativeBackgroundColor) == reported.background)
            // The caret is painted from the foreground when no explicit cursor colour is set.
            #expect(reported.cursor == reported.foreground)
        }
    }

    @Test func pureBlackResolvesItsOwnPanel() {
        let pureBlack = PaseoTerminalBackground.defaultColors(
            style: .dark, pureBlack: true, themeChoice: .system)
        let dark = PaseoTerminalBackground.defaultColors(
            style: .dark, pureBlack: false, themeChoice: .system)
        #expect(pureBlack.background != dark.background)
    }

    private func hex(_ color: UIColor) -> String {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        color.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        func channel(_ value: CGFloat) -> Int {
            Int((min(max(value, 0), 1) * 255).rounded())
        }
        let packed = (channel(red) << 16) | (channel(green) << 8) | channel(blue)
        let digits = String(packed, radix: 16, uppercase: true)
        return "#" + String(repeating: "0", count: max(0, 6 - digits.count)) + digits
    }
}
#endif

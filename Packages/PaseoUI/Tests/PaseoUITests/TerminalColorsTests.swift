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
}
#endif
